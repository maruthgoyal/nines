package nines

import (
	"sync"
	"time"
)

// limiter allows a burst of n, refilled over the given time, for each name. It counts on this machine only;
// what a person can spend is counted in the database.
type limiter struct {
	mu   sync.Mutex
	most float64
	rate float64 // per second
	left map[string]*bucket
	now  func() time.Time
}

type bucket struct {
	n  float64
	at time.Time
}

// atOnce is how many requests each name may have open at the same time, on this machine.
type atOnce struct {
	mu   sync.Mutex
	most int
	open map[string]int
}

func newAtOnce(n int) *atOnce { return &atOnce{most: n, open: map[string]int{}} }

// start returns what to call at the end, or nil when it's one too many.
func (a *atOnce) start(name string) func() {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.open[name] >= a.most {
		return nil
	}
	a.open[name]++
	return func() {
		a.mu.Lock()
		defer a.mu.Unlock()
		if a.open[name]--; a.open[name] == 0 {
			delete(a.open, name)
		}
	}
}

func newLimiter(n int, per time.Duration) *limiter {
	return &limiter{most: float64(n), rate: float64(n) / per.Seconds(), left: map[string]*bucket{}, now: time.Now}
}

// take returns how long to wait, or zero when it's fine to go on.
func (l *limiter) take(name string) time.Duration { return l.use(name, 1) }

// look is take without using anything up.
func (l *limiter) look(name string) time.Duration { return l.use(name, 0) }

func (l *limiter) use(name string, n float64) time.Duration {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	if len(l.left) > 50_000 {
		for k, b := range l.left {
			if b.n+now.Sub(b.at).Seconds()*l.rate >= l.most {
				delete(l.left, k)
			}
		}
	}
	b := l.left[name]
	if b == nil {
		b = &bucket{n: l.most, at: now}
		l.left[name] = b
	}
	b.n = min(l.most, b.n+now.Sub(b.at).Seconds()*l.rate)
	b.at = now
	if b.n < 1 {
		return time.Duration((1 - b.n) / l.rate * float64(time.Second))
	}
	b.n -= n
	return 0
}
