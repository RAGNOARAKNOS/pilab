package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
	"time"
)

func fakeHost(t *testing.T, stat string) hostFS {
	t.Helper()
	d := t.TempDir()
	write := func(name, body string) {
		p := filepath.Join(d, name)
		os.MkdirAll(filepath.Dir(p), 0o755)
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("stat", stat)
	write("meminfo", "MemTotal: 1000 kB\nMemFree: 100 kB\nMemAvailable: 750 kB\n")
	write("uptime", "123.45 400.00\n")
	write("class/thermal/thermal_zone0/temp", "56478\n")
	return hostFS{proc: d, sys: d, disk: d}
}

func TestMonitor(t *testing.T) {
	h := fakeHost(t, "cpu  100 0 100 700 100 0 0 0 50 0\ncpu0 1 1 1 1\ncpu1 1 1 1 1\nintr 5\n")
	m := newMonitor(h, "pi")
	os.WriteFile(filepath.Join(h.proc, "stat"), []byte("cpu  120 0 110 760 110 0 0 0 90 0\ncpu0 1 1 1 1\ncpu1 1 1 1 1\n"), 0o644)
	start := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	if err := m.sample(start); err != nil {
		t.Fatal(err)
	}
	got, hist := m.snapshot()
	if got.CPU != 30 || got.Cores != 2 || got.MemUsed != 250*1024 || got.Uptime != 123.45 || got.Temp == nil || *got.Temp != 56.478 {
		t.Errorf("host = %+v", got)
	}
	if got.DiskTotal == 0 || got.DiskUsed > got.DiskTotal {
		t.Errorf("disk = %d of %d", got.DiskUsed, got.DiskTotal)
	}
	if len(hist) != 0 {
		t.Errorf("history before a full step: %v", hist)
	}
	for i := 1; i <= historyLen+10; i++ {
		m.sample(start.Add(time.Duration(i) * historyStep))
	}
	if _, hist = m.snapshot(); len(hist) != historyLen || hist[0].Mem != 25 || !hist[historyLen-1].T.Equal(start.Add(time.Duration(historyLen+9)*historyStep)) {
		t.Errorf("history: %d points, first %+v, last %+v", len(hist), hist[0], hist[len(hist)-1])
	}
}

const testCluster = `{
 "/apis/apps/v1/deployments": {"items":[
  {"metadata":{"name":"web","namespace":"shop"},"spec":{"replicas":1,"selector":{"matchLabels":{"app":"web"}},"template":{"spec":{"containers":[{"image":"127.0.0.1:5000/web:1.2@sha256:abc"}]}}},"status":{"readyReplicas":1}},
  {"metadata":{"name":"stopped","namespace":"shop"},"spec":{"replicas":0,"selector":{"matchLabels":{"app":"stopped"}},"template":{"spec":{"containers":[{"image":"127.0.0.1:5000/stopped"}]}}},"status":{}},
  {"metadata":{"name":"traefik","namespace":"kube-system"},"spec":{"replicas":1,"selector":{"matchLabels":{"app":"traefik"}},"template":{"spec":{"containers":[{"image":"traefik:3"}]}}},"status":{}}]},
 "/apis/apps/v1/statefulsets": {"items":[]},
 "/apis/apps/v1/daemonsets": {"items":[
  {"metadata":{"name":"svclb-web-123","namespace":"kube-system"},"status":{"numberReady":1,"desiredNumberScheduled":1}}]},
 "/api/v1/pods": {"items":[
  {"metadata":{"namespace":"shop","labels":{"app":"web","x":"y"}},"status":{"phase":"Running","startTime":"2026-01-01T10:00:00Z","containerStatuses":[{"restartCount":2}]}},
  {"metadata":{"namespace":"shop","labels":{"app":"web"}},"status":{"phase":"Failed","startTime":"2025-01-01T10:00:00Z","containerStatuses":[{"restartCount":9}]}},
  {"metadata":{"namespace":"other","labels":{"app":"web"}},"status":{"phase":"Running","containerStatuses":[{"restartCount":9}]}}]},
 "/api/v1/services": {"items":[
  {"metadata":{"name":"lan","namespace":"shop"},"spec":{"type":"LoadBalancer","selector":{"app":"web"},"ports":[{"port":8081}]}},
  {"metadata":{"name":"hidden","namespace":"shop","annotations":{"pilab/link":"none"}},"spec":{"type":"LoadBalancer","selector":{"app":"web"},"ports":[{"port":9000}]}},
  {"metadata":{"name":"inside","namespace":"shop"},"spec":{"type":"ClusterIP","selector":{"app":"web"},"ports":[{"port":80}]}},
  {"metadata":{"name":"traefik","namespace":"kube-system"},"spec":{"type":"LoadBalancer","selector":{"app":"traefik"},"ports":[{"port":80}]}}]},
 "/apis/batch/v1/cronjobs": {"items":[
  {"metadata":{"name":"nightly","namespace":"shop"},"spec":{"schedule":"0 1 * * *","jobTemplate":{"spec":{"template":{"spec":{"containers":[{"image":"web:1.2"}]}}}}}},
  {"metadata":{"name":"new","namespace":"shop"},"spec":{"schedule":"0 2 * * *"}}]},
 "/apis/batch/v1/jobs": {"items":[
  {"metadata":{"namespace":"shop","ownerReferences":[{"kind":"CronJob","name":"nightly"}]},"status":{"startTime":"2026-01-02T01:00:00Z","conditions":[{"type":"FailureTarget","status":"True"},{"type":"Failed","status":"True"}]}},
  {"metadata":{"namespace":"shop","ownerReferences":[{"kind":"CronJob","name":"nightly"}]},"status":{"startTime":"2026-01-01T01:00:00Z","conditions":[{"type":"Complete","status":"True"}]}}]},
 "/version": {"gitVersion":"v1.37.4+k3s1"}
}`

func testKube(t *testing.T, status int) *kube {
	t.Helper()
	var body map[string]json.RawMessage
	if err := json.Unmarshal([]byte(testCluster), &body); err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer secret" || r.Method != "GET" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		w.WriteHeader(status)
		w.Write(body[r.URL.Path])
	}))
	t.Cleanup(srv.Close)
	return &kube{base: srv.URL, token: func() (string, error) { return "secret", nil }, http: srv.Client()}
}

func TestApps(t *testing.T) {
	apps, version, err := testKube(t, 200).apps()
	if err != nil {
		t.Fatal(err)
	}
	if version != "v1.37.4+k3s1" {
		t.Errorf("version = %q", version)
	}
	by := map[string]App{}
	for _, a := range apps {
		by[a.Name] = a
	}
	if len(apps) != 5 {
		t.Errorf("want 5 apps without the svclb helper, got %d", len(apps))
	}
	if w := by["web"]; !w.Up || w.Version != "1.2" || w.Restarts != 2 || len(w.Ports) != 1 || w.Ports[0] != 8081 || w.Since == nil || w.Since.Year() != 2026 {
		t.Errorf("web = %+v", w)
	}
	if s := by["stopped"]; s.Up || s.Version != "latest" {
		t.Errorf("stopped = %+v", s)
	}
	if tr := by["traefik"]; tr.Up || !tr.System || tr.Ports != nil {
		t.Errorf("traefik = %+v", tr)
	}
	if n := by["nightly"]; n.Up || n.LastOK == nil || *n.LastOK || n.LastRun.Day() != 2 {
		t.Errorf("nightly should report its latest, failed run: %+v", n)
	}
	if n := by["new"]; !n.Up || n.LastRun != nil || n.LastOK != nil {
		t.Errorf("new = %+v", n)
	}
}

func TestClusterErrorIsReported(t *testing.T) {
	m := newMonitor(fakeHost(t, "cpu 1 1 1 1 1 1 1 1\n"), "pi")
	s := collect(m, testKube(t, 403))
	if s.ClusterError == "" || s.Apps == nil {
		t.Errorf("status = %+v", s)
	}
}

func TestHandler(t *testing.T) {
	site := http.FS(fstest.MapFS{"index.html": {Data: []byte("<html>page")}})
	h := handler(func() Status { return demo("ok", time.Now()) }, site)
	do := func(method, path string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(method, path, nil))
		return w
	}
	if w := do("GET", "/"); w.Code != 200 || !strings.Contains(w.Body.String(), "page") || w.Header().Get("Content-Security-Policy") == "" {
		t.Errorf("index: %d", w.Code)
	}
	var s Status
	if w := do("GET", "/api/status"); json.Unmarshal(w.Body.Bytes(), &s) != nil || len(s.History) != historyLen {
		t.Errorf("api: %d", w.Code)
	}
	if w := do("POST", "/api/status"); w.Code != http.StatusMethodNotAllowed {
		t.Errorf("POST = %d", w.Code)
	}
}

func TestCached(t *testing.T) {
	n := 0
	f := cached(time.Hour, func() Status { n++; return Status{} })
	f()
	f()
	if n != 1 {
		t.Errorf("ran %d times", n)
	}
}
