package ratelimit

import (
	"sync"
	"time"
)

type Limiter struct {
	mu   sync.Mutex
	hits map[string][]time.Time
}

func New() *Limiter {
	l := &Limiter{hits: map[string][]time.Time{}}
	go l.gc()
	return l
}

func (l *Limiter) Allow(key string, limit int, window time.Duration) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	cut := time.Now().Add(-window)
	kept := l.hits[key][:0]
	for _, t := range l.hits[key] {
		if t.After(cut) {
			kept = append(kept, t)
		}
	}
	if len(kept) >= limit {
		l.hits[key] = kept
		return false
	}
	l.hits[key] = append(kept, time.Now())
	return true
}

func (l *Limiter) gc() {
	for range time.Tick(10 * time.Minute) {
		l.mu.Lock()
		for k, v := range l.hits {
			if len(v) == 0 {
				delete(l.hits, k)
			}
		}
		l.mu.Unlock()
	}
}
