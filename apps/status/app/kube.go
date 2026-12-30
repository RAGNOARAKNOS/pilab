package main

import (
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"sort"
	"strings"
	"sync"
	"time"
)

// App is one deployed workload or scheduled job.
type App struct {
	Name      string     `json:"name"`
	Namespace string     `json:"namespace"`
	System    bool       `json:"system"` // part of k3s itself
	Up        bool       `json:"up"`
	Ready     int        `json:"ready"`
	Want      int        `json:"want"`
	Version   string     `json:"version"`
	Restarts  int        `json:"restarts"`
	Since     *time.Time `json:"since"`           // when its oldest running pod started
	Ports     []int      `json:"ports,omitempty"` // home-network ports that serve a web page

	Schedule string     `json:"schedule,omitempty"` // set for scheduled jobs only
	LastRun  *time.Time `json:"lastRun,omitempty"`
	LastOK   *bool      `json:"lastOk,omitempty"` // null while running or never run
}

// linkAnnotation set to "none" on a Service stops the page linking to it.
const linkAnnotation = "pilab/link"

const saDir = "/var/run/secrets/kubernetes.io/serviceaccount/"

type kube struct {
	base  string
	token func() (string, error)
	http  *http.Client
}

var clusterClient = sync.OnceValues(func() (*http.Client, error) {
	ca, err := os.ReadFile(saDir + "ca.crt")
	if err != nil {
		return nil, err
	}
	pool := x509.NewCertPool()
	if !pool.AppendCertsFromPEM(ca) {
		return nil, fmt.Errorf("no certificates in ca.crt")
	}
	return &http.Client{Timeout: 8 * time.Second, Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: pool}}}, nil
})

func newKube() *kube {
	k := &kube{
		base: "https://" + net.JoinHostPort(os.Getenv("KUBERNETES_SERVICE_HOST"), os.Getenv("KUBERNETES_SERVICE_PORT")),
		// Kubernetes replaces the token file regularly, so read it each time.
		token: func() (string, error) {
			b, err := os.ReadFile(saDir + "token")
			return strings.TrimSpace(string(b)), err
		},
	}
	k.http, _ = clusterClient()
	return k
}

func (k *kube) get(path string, into any) error {
	if k.http == nil {
		return fmt.Errorf("not running in a cluster")
	}
	token, err := k.token()
	if err != nil {
		return err
	}
	req, err := http.NewRequest("GET", k.base+path, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+token)
	res, err := k.http.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		io.Copy(io.Discard, res.Body)
		return fmt.Errorf("GET %s: %s", path, res.Status)
	}
	return json.NewDecoder(res.Body).Decode(into)
}

type meta struct {
	Name            string            `json:"name"`
	Namespace       string            `json:"namespace"`
	Labels          map[string]string `json:"labels"`
	Annotations     map[string]string `json:"annotations"`
	OwnerReferences []struct {
		Kind, Name string
	} `json:"ownerReferences"`
}

type podSpec struct {
	Containers []struct {
		Image string `json:"image"`
	} `json:"containers"`
}

type podTemplate struct {
	Spec podSpec `json:"spec"`
}

type workload struct {
	Metadata meta `json:"metadata"`
	Spec     struct {
		Replicas *int `json:"replicas"`
		Selector struct {
			MatchLabels map[string]string `json:"matchLabels"`
		} `json:"selector"`
		Template podTemplate `json:"template"`
	} `json:"spec"`
	Status struct {
		ReadyReplicas          int `json:"readyReplicas"`
		NumberReady            int `json:"numberReady"`            // DaemonSet
		DesiredNumberScheduled int `json:"desiredNumberScheduled"` // DaemonSet
	} `json:"status"`
}

type pod struct {
	Metadata meta `json:"metadata"`
	Status   struct {
		Phase             string     `json:"phase"`
		StartTime         *time.Time `json:"startTime"`
		ContainerStatuses []struct {
			RestartCount int `json:"restartCount"`
		} `json:"containerStatuses"`
	} `json:"status"`
}

type service struct {
	Metadata meta `json:"metadata"`
	Spec     struct {
		Type     string            `json:"type"`
		Selector map[string]string `json:"selector"`
		Ports    []struct {
			Port int `json:"port"`
		} `json:"ports"`
	} `json:"spec"`
}

type cronJob struct {
	Metadata meta `json:"metadata"`
	Spec     struct {
		Schedule    string `json:"schedule"`
		JobTemplate struct {
			Spec struct {
				Template podTemplate `json:"template"`
			} `json:"spec"`
		} `json:"jobTemplate"`
	} `json:"spec"`
}

type job struct {
	Metadata meta `json:"metadata"`
	Status   struct {
		StartTime  *time.Time `json:"startTime"`
		Conditions []struct {
			Type, Status string
		} `json:"conditions"`
	} `json:"status"`
}

type list[T any] struct {
	Items []T `json:"items"`
}

type clusterState struct {
	workloads []workload
	daemons   []workload
	pods      []pod
	services  []service
	cronJobs  []cronJob
	jobs      []job
}

func (k *kube) apps() ([]App, string, error) {
	var deploys, sets, daemons list[workload]
	var pods list[pod]
	var services list[service]
	var crons list[cronJob]
	var jobs list[job]
	var version struct{ GitVersion string }
	for path, into := range map[string]any{
		"/apis/apps/v1/deployments":  &deploys,
		"/apis/apps/v1/statefulsets": &sets,
		"/apis/apps/v1/daemonsets":   &daemons,
		"/api/v1/pods":               &pods,
		"/api/v1/services":           &services,
		"/apis/batch/v1/cronjobs":    &crons,
		"/apis/batch/v1/jobs":        &jobs,
		"/version":                   &version,
	} {
		if err := k.get(path, into); err != nil {
			return nil, "", err
		}
	}
	return summarise(clusterState{append(deploys.Items, sets.Items...), daemons.Items, pods.Items, services.Items, crons.Items, jobs.Items}), version.GitVersion, nil
}

func summarise(c clusterState) []App {
	apps := []App{}
	add := func(w workload, ready, want int) {
		a := App{
			Name: w.Metadata.Name, Namespace: w.Metadata.Namespace, System: isSystem(w.Metadata.Namespace),
			Ready: ready, Want: want, Up: want > 0 && ready >= want, Version: imageVersion(w.Spec.Template.Spec),
		}
		for _, p := range c.pods {
			if p.Metadata.Namespace != a.Namespace || p.Status.Phase == "Succeeded" || p.Status.Phase == "Failed" || !matches(w.Spec.Selector.MatchLabels, p.Metadata.Labels) {
				continue
			}
			for _, s := range p.Status.ContainerStatuses {
				a.Restarts += s.RestartCount
			}
			if t := p.Status.StartTime; t != nil && (a.Since == nil || t.Before(*a.Since)) {
				a.Since = t
			}
		}
		if !a.System {
			for _, s := range c.services {
				if s.Metadata.Namespace == a.Namespace && s.Spec.Type == "LoadBalancer" && s.Metadata.Annotations[linkAnnotation] != "none" &&
					len(s.Spec.Ports) > 0 && matches(s.Spec.Selector, w.Spec.Selector.MatchLabels) {
					a.Ports = append(a.Ports, s.Spec.Ports[0].Port)
				}
			}
			sort.Ints(a.Ports)
		}
		apps = append(apps, a)
	}
	for _, w := range c.workloads {
		want := 1
		if w.Spec.Replicas != nil {
			want = *w.Spec.Replicas
		}
		add(w, w.Status.ReadyReplicas, want)
	}
	for _, w := range c.daemons {
		// svclb-* are k3s's per-port helpers, one for every published Service.
		if !strings.HasPrefix(w.Metadata.Name, "svclb-") {
			add(w, w.Status.NumberReady, w.Status.DesiredNumberScheduled)
		}
	}
	for _, cj := range c.cronJobs {
		a := App{
			Name: cj.Metadata.Name, Namespace: cj.Metadata.Namespace, System: isSystem(cj.Metadata.Namespace),
			Version: imageVersion(cj.Spec.JobTemplate.Spec.Template.Spec), Schedule: cj.Spec.Schedule, Up: true,
		}
		for _, j := range c.jobs {
			if j.Metadata.Namespace != a.Namespace || !ownedBy(j.Metadata, cj.Metadata.Name) || j.Status.StartTime == nil {
				continue
			}
			if a.LastRun != nil && !j.Status.StartTime.After(*a.LastRun) {
				continue
			}
			a.LastRun, a.LastOK, a.Up = j.Status.StartTime, nil, true
			for _, cond := range j.Status.Conditions {
				if cond.Status == "True" && (cond.Type == "Complete" || cond.Type == "Failed") {
					ok := cond.Type == "Complete"
					a.LastOK, a.Up = &ok, ok
				}
			}
		}
		apps = append(apps, a)
	}
	sort.Slice(apps, func(i, j int) bool {
		if apps[i].Namespace != apps[j].Namespace {
			return apps[i].Namespace < apps[j].Namespace
		}
		return apps[i].Name < apps[j].Name
	})
	return apps
}

func isSystem(namespace string) bool { return strings.HasPrefix(namespace, "kube-") }

func ownedBy(m meta, cronJob string) bool {
	for _, o := range m.OwnerReferences {
		if o.Kind == "CronJob" && o.Name == cronJob {
			return true
		}
	}
	return false
}

// matches reports whether every selector label is present. An empty selector
// matches nothing.
func matches(selector, labels map[string]string) bool {
	for k, v := range selector {
		if labels[k] != v {
			return false
		}
	}
	return len(selector) > 0
}

func imageVersion(s podSpec) string {
	if len(s.Containers) == 0 {
		return ""
	}
	image, _, _ := strings.Cut(s.Containers[0].Image, "@")
	name := image[strings.LastIndex(image, "/")+1:]
	if _, tag, ok := strings.Cut(name, ":"); ok {
		return tag
	}
	return "latest"
}
