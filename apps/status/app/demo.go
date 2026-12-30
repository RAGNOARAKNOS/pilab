package main

import (
	"math"
	"time"
)

// demo returns made-up data for trying the page without a cluster.
func demo(mode string, now time.Time) Status {
	alert := mode == "alert"
	ago := func(d time.Duration) *time.Time { t := now.Add(-d); return &t }
	yes, temp := true, 56.4
	s := Status{
		Time: now,
		Host: Host{Name: "demo-pi", K3s: "v1.37.4+k3s1", CPU: 11.8, Cores: 4, MemUsed: 1700 << 20, MemTotal: 7795 << 20,
			DiskUsed: 8 << 30, DiskTotal: 117 << 30, Temp: &temp, Uptime: 3*86400 + 7*3600},
		Apps: []App{
			{Name: "humbugs", Namespace: "humbugs", Up: true, Ready: 1, Want: 1, Version: "0.2.1", Since: ago(26 * time.Hour), Ports: []int{8081}},
			{Name: "scrape", Namespace: "humbugs", Up: true, Version: "0.2.1", Schedule: "17 */3 * * *", LastRun: ago(71 * time.Minute), LastOK: &yes},
			{Name: "coredns", Namespace: "kube-system", System: true, Up: true, Ready: 1, Want: 1, Version: "1.15.0", Restarts: 1, Since: ago(79 * time.Hour)},
			{Name: "local-path-provisioner", Namespace: "kube-system", System: true, Up: true, Ready: 1, Want: 1, Version: "v0.0.38", Restarts: 1, Since: ago(79 * time.Hour)},
			{Name: "metrics-server", Namespace: "kube-system", System: true, Up: true, Ready: 1, Want: 1, Version: "v0.9.1", Restarts: 1, Since: ago(79 * time.Hour)},
			{Name: "traefik", Namespace: "kube-system", System: true, Up: true, Ready: 1, Want: 1, Version: "3.8.1", Restarts: 1, Since: ago(79 * time.Hour)},
			{Name: "nginx-proxy-manager", Namespace: "nginx-proxy-manager", Up: true, Ready: 1, Want: 1, Version: "2.17.1", Since: ago(26 * time.Hour), Ports: []int{8181}},
			{Name: "status", Namespace: "status", Up: true, Ready: 1, Want: 1, Version: "0.1.0", Since: ago(12 * time.Minute), Ports: []int{8082}},
			{Name: "uptime-kuma", Namespace: "uptime-kuma", Up: true, Ready: 1, Want: 1, Version: "2.5.13-slim-rootless", Since: ago(26 * time.Hour), Ports: []int{3001}},
		},
	}
	for i := range historyLen {
		x := float64(i)
		cpu := 11 + 5*math.Sin(x/7) + 3*math.Sin(x/2.3)
		if alert && i > 95 {
			cpu = math.Min(94, cpu+float64(i-95)*4)
		}
		s.History = append(s.History, Point{T: now.Add(time.Duration(i-historyLen) * historyStep), CPU: cpu, Mem: 21 + 1.5*math.Sin(x/20)})
	}
	if alert {
		no := false
		s.Host.CPU, s.Host.MemUsed = 93.6, 6500<<20
		s.Apps[0].Up, s.Apps[0].Ready, s.Apps[0].Since = false, 0, nil
		s.Apps[1].Up, s.Apps[1].LastOK = false, &no
	}
	return s
}
