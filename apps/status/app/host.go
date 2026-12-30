package main

import (
	"bufio"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

// Host is the state of the machine. /proc and /sys inside an ordinary container
// already describe the whole host, so no special access is needed.
type Host struct {
	Name      string   `json:"name"`
	K3s       string   `json:"k3s"`
	CPU       float64  `json:"cpu"` // percent of all cores
	Cores     int      `json:"cores"`
	MemUsed   uint64   `json:"memUsed"` // bytes
	MemTotal  uint64   `json:"memTotal"`
	DiskUsed  uint64   `json:"diskUsed"`
	DiskTotal uint64   `json:"diskTotal"` // usable by normal users, as df counts it
	Temp      *float64 `json:"temp"`      // Celsius; null if there is no sensor
	Uptime    float64  `json:"uptime"`    // seconds
}

// Point is one entry in the chart, averaged over historyStep.
type Point struct {
	T   time.Time `json:"t"`
	CPU float64   `json:"cpu"`
	Mem float64   `json:"mem"` // percent
}

const (
	sampleEvery = 5 * time.Second
	historyStep = 30 * time.Second
	historyLen  = int(time.Hour / historyStep)
)

type hostFS struct{ proc, sys, disk string }

type cpuTimes struct{ busy, total uint64 }

func (h hostFS) cpu() (cpuTimes, int, error) {
	f, err := os.Open(filepath.Join(h.proc, "stat"))
	if err != nil {
		return cpuTimes{}, 0, err
	}
	defer f.Close()
	var t cpuTimes
	cores := 0
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		fields := strings.Fields(sc.Text())
		if len(fields) == 0 || !strings.HasPrefix(fields[0], "cpu") {
			continue
		}
		if fields[0] != "cpu" {
			cores++
			continue
		}
		// user nice system idle iowait irq softirq steal; guest is already in user
		for i, v := range fields[1:min(len(fields), 9)] {
			n, err := strconv.ParseUint(v, 10, 64)
			if err != nil {
				return cpuTimes{}, 0, fmt.Errorf("parse stat: %w", err)
			}
			t.total += n
			if i != 3 && i != 4 {
				t.busy += n
			}
		}
	}
	if t.total == 0 {
		return t, cores, fmt.Errorf("no cpu line in stat")
	}
	return t, cores, sc.Err()
}

func (h hostFS) memory() (used, total uint64, err error) {
	b, err := os.ReadFile(filepath.Join(h.proc, "meminfo"))
	if err != nil {
		return 0, 0, err
	}
	kb := map[string]uint64{}
	for line := range strings.Lines(string(b)) {
		if f := strings.Fields(line); len(f) >= 2 {
			kb[f[0]], _ = strconv.ParseUint(f[1], 10, 64)
		}
	}
	total, avail := kb["MemTotal:"]*1024, kb["MemAvailable:"]*1024
	if total == 0 || avail > total {
		return 0, 0, fmt.Errorf("unexpected meminfo")
	}
	return total - avail, total, nil
}

func (h hostFS) diskUse() (used, total uint64, err error) {
	var s syscall.Statfs_t
	if err := syscall.Statfs(h.disk, &s); err != nil {
		return 0, 0, err
	}
	size := uint64(s.Bsize)
	used = (s.Blocks - s.Bfree) * size
	return used, used + s.Bavail*size, nil
}

func (h hostFS) temp() *float64 {
	b, err := os.ReadFile(filepath.Join(h.sys, "class/thermal/thermal_zone0/temp"))
	if err != nil {
		return nil
	}
	m, err := strconv.ParseFloat(strings.TrimSpace(string(b)), 64)
	if err != nil {
		return nil
	}
	c := m / 1000
	return &c
}

func (h hostFS) uptime() float64 {
	b, err := os.ReadFile(filepath.Join(h.proc, "uptime"))
	if err != nil {
		return 0
	}
	first, _, _ := strings.Cut(string(b), " ")
	s, _ := strconv.ParseFloat(first, 64)
	return s
}

// monitor samples the host in the background and remembers the last hour.
type monitor struct {
	fs      hostFS
	mu      sync.Mutex
	host    Host
	prev    cpuTimes
	history []Point
	bucket  time.Time
	n       int
	sumCPU  float64
	sumMem  float64
}

func newMonitor(fs hostFS, name string) *monitor {
	m := &monitor{fs: fs, host: Host{Name: name}}
	m.prev, m.host.Cores, _ = fs.cpu()
	return m
}

func (m *monitor) run() {
	time.Sleep(time.Second) // a first CPU reading needs two samples
	for {
		if err := m.sample(time.Now()); err != nil {
			log.Print("sample host: ", err)
		}
		time.Sleep(sampleEvery)
	}
}

func (m *monitor) sample(now time.Time) error {
	cpu, cores, err := m.fs.cpu()
	if err != nil {
		return err
	}
	memUsed, memTotal, err := m.fs.memory()
	if err != nil {
		return err
	}
	diskUsed, diskTotal, err := m.fs.diskUse()
	if err != nil {
		return err
	}

	m.mu.Lock()
	defer m.mu.Unlock()
	if cpu.total > m.prev.total && cpu.busy >= m.prev.busy {
		m.host.CPU = 100 * float64(cpu.busy-m.prev.busy) / float64(cpu.total-m.prev.total)
	}
	m.prev = cpu
	m.host.Cores = cores
	m.host.MemUsed, m.host.MemTotal = memUsed, memTotal
	m.host.DiskUsed, m.host.DiskTotal = diskUsed, diskTotal
	m.host.Temp, m.host.Uptime = m.fs.temp(), m.fs.uptime()

	if b := now.Truncate(historyStep); !b.Equal(m.bucket) {
		m.flush()
		m.bucket = b
	}
	m.n++
	m.sumCPU += m.host.CPU
	m.sumMem += 100 * float64(memUsed) / float64(memTotal)
	return nil
}

func (m *monitor) flush() {
	if m.n == 0 {
		return
	}
	n := float64(m.n)
	m.history = append(m.history, Point{T: m.bucket, CPU: m.sumCPU / n, Mem: m.sumMem / n})
	if extra := len(m.history) - historyLen; extra > 0 {
		m.history = append([]Point(nil), m.history[extra:]...)
	}
	m.n, m.sumCPU, m.sumMem = 0, 0, 0
}

func (m *monitor) snapshot() (Host, []Point) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.host, append([]Point{}, m.history...)
}
