// Command status serves a read-only page showing what runs on the cluster and
// how busy the Pi is.
//
//	DEMO=ok | DEMO=alert   serve sample data instead of reading a cluster
package main

import (
	"embed"
	"encoding/json"
	"io/fs"
	"log"
	"net/http"
	"os"
	"sync"
	"time"
)

//go:embed all:web/dist
var dist embed.FS

// Status is everything the page shows.
type Status struct {
	Time         time.Time `json:"time"`
	Host         Host      `json:"host"`
	History      []Point   `json:"history"`
	Apps         []App     `json:"apps"`
	ClusterError string    `json:"clusterError,omitempty"`
}

func main() {
	var source func() Status
	if mode := os.Getenv("DEMO"); mode != "" {
		source = func() Status { return demo(mode, time.Now()) }
	} else {
		mon := newMonitor(hostFS{proc: "/proc", sys: "/sys", disk: "/"}, os.Getenv("NODE_NAME"))
		go mon.run()
		source = cached(5*time.Second, func() Status { return collect(mon, newKube()) })
	}

	site, err := fs.Sub(dist, "web/dist")
	if err != nil {
		log.Fatal(err)
	}
	srv := &http.Server{
		Addr:              ":8080",
		Handler:           handler(source, http.FS(site)),
		ReadHeaderTimeout: 5 * time.Second,
		WriteTimeout:      30 * time.Second,
	}
	log.Print("status page listening on ", srv.Addr)
	log.Fatal(srv.ListenAndServe())
}

func handler(source func() Status, site http.FileSystem) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok")) })
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "no-store")
		if err := json.NewEncoder(w).Encode(source()); err != nil {
			log.Print("write response: ", err)
		}
	})
	mux.Handle("GET /", http.FileServer(site))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Security-Policy", "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		mux.ServeHTTP(w, r)
	})
}

func collect(mon *monitor, k *kube) Status {
	s := Status{Time: time.Now(), Apps: []App{}}
	s.Host, s.History = mon.snapshot()
	apps, version, err := k.apps()
	if err != nil {
		log.Print("read cluster: ", err)
		s.ClusterError = "The Kubernetes API isn't answering."
		return s
	}
	s.Apps, s.Host.K3s = apps, version
	return s
}

// cached limits how often f runs, however many browsers are watching.
func cached(ttl time.Duration, f func() Status) func() Status {
	var mu sync.Mutex
	var last Status
	var at time.Time
	return func() Status {
		mu.Lock()
		defer mu.Unlock()
		if time.Since(at) >= ttl {
			last, at = f(), time.Now()
		}
		return last
	}
}
