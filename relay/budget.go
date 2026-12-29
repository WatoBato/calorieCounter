package main

import (
	"encoding/json"
	"io/fs"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

// Railway's prices, read on 29 December 2026, in dollars per second or per byte.
const (
	secondsPerMonth  = 30 * 24 * 3600
	pricePerCPU      = 20.0 / secondsPerMonth
	pricePerMemoryGB = 10.0 / secondsPerMonth
	pricePerDiskGB   = 0.15 / secondsPerMonth
	pricePerGBOut    = 0.05
	gigabyte         = 1e9
)

// budget adds up what this service costs in a calendar month and says when to stop taking work.
// It meters itself, so it is an estimate. Past the limit it answers 429. A little later it shuts, because
// saying no costs money too when someone floods it.
type budget struct {
	mu       sync.Mutex
	file     string
	limit    float64
	now      func() time.Time
	usage    func() (cpu time.Duration, memoryBytes, diskBytes int64)
	bytesOut int64

	lastTick time.Time
	lastCPU  time.Duration
	Month    string  `json:"month"`
	Dollars  float64 `json:"dollars"`
}

func newBudget(folder string, limit float64) *budget {
	b := &budget{file: filepath.Join(folder, "budget.json"), limit: limit, now: time.Now, usage: func() (time.Duration, int64, int64) {
		return processCPU(), containerMemory(), diskUsed(folder)
	}}
	if data, err := os.ReadFile(b.file); err == nil {
		json.Unmarshal(data, b)
	}
	return b
}

// tick books the time since the last tick. Called every minute while the container is awake.
func (b *budget) tick() {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := b.now()
	cpu, memory, disk := b.usage()
	if month := now.UTC().Format("2006-01"); month != b.Month {
		b.Month, b.Dollars = month, 0
	}
	if !b.lastTick.IsZero() {
		// Capped, so that a frozen container that wakes up is not billed for its sleep.
		seconds := min(now.Sub(b.lastTick).Seconds(), 120)
		b.Dollars += seconds*(float64(memory)/gigabyte*pricePerMemoryGB) + (cpu-b.lastCPU).Seconds()*pricePerCPU
	}
	b.Dollars += float64(b.bytesOut) / gigabyte * pricePerGBOut
	b.lastTick, b.lastCPU, b.bytesOut = now, cpu, 0
	// Disk costs money asleep or awake, so the whole month is set aside at today's size.
	b.Dollars = max(b.Dollars, float64(disk)/gigabyte*pricePerDiskGB*secondsPerMonth)
	if data, err := json.Marshal(b); err == nil {
		os.WriteFile(b.file, data, 0o600)
	}
}

func (b *budget) sent(bytes int64) {
	b.mu.Lock()
	b.bytesOut += bytes
	b.mu.Unlock()
}

// left says whether there is money left, and if not, when the next month starts.
func (b *budget) left() (bool, time.Time) {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := b.now().UTC()
	reset := time.Date(now.Year(), now.Month()+1, 1, 0, 0, 0, 0, time.UTC)
	spent := b.Dollars + float64(b.bytesOut)/gigabyte*pricePerGBOut
	return now.Format("2006-01") != b.Month || spent < b.limit, reset
}

// The money for refusals between the limit and shutting.
const refusalDollars = 0.05

// shutFor says how long the server has to stay shut, or 0.
func (b *budget) shutFor() time.Duration {
	ok, reset := b.left()
	b.mu.Lock()
	defer b.mu.Unlock()
	if ok || b.Dollars < b.limit+refusalDollars {
		return 0
	}
	return reset.Sub(b.now())
}

func processCPU() time.Duration {
	var used syscall.Rusage
	if syscall.Getrusage(syscall.RUSAGE_SELF, &used) != nil {
		return 0
	}
	return time.Duration(used.Utime.Nano() + used.Stime.Nano())
}

// containerMemory reads the whole container's memory, which is what Railway bills.
func containerMemory() int64 {
	data, err := os.ReadFile("/sys/fs/cgroup/memory.current")
	if err != nil {
		return 64 << 20 // unknown: assume plenty
	}
	bytes, _ := strconv.ParseInt(strings.TrimSpace(string(data)), 10, 64)
	return bytes
}

// diskUsed adds up our own files, plus room for what an empty volume holds.
func diskUsed(folder string) int64 {
	total := int64(100e6)
	filepath.WalkDir(folder, func(_ string, entry fs.DirEntry, err error) error {
		if err == nil && !entry.IsDir() {
			if info, err := entry.Info(); err == nil {
				total += info.Size()
			}
		}
		return nil
	})
	return total
}
