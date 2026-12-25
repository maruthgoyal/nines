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

func newLimiter(n int, per time.Duration) *limiter {
	return &limiter{most: float64(n), rate: float64(n) / per.Seconds(), left: map[string]*bucket{}, now: time.Now}
}

// take returns how long to wait, or zero when it's fine to go on.
func (l *limiter) take(name string) time.Duration {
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
	b.n--
	return 0
}
