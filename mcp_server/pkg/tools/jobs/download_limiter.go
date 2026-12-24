package jobs

import (
	"context"
	"errors"
	"sync"
	"time"
)

// Load-tested with 16 MB logs, the largest loghub2 keeps. One loghub2 replica
// (800Mi) peaked at 410Mi with 4 parallel downloads, 735Mi with 8, and was OOM-killed with 12.
const (
	maxParallelDownloads        = 4
	maxParallelDownloadsPerUser = 2
	downloadSlotTimeout         = 10 * time.Second
)

var errDownloadsBusy = errors.New("too many job logs are being downloaded right now")

// downloadLimiter caps parallel log downloads for the pod and for each user.
type downloadLimiter struct {
	maxTotal   int
	maxPerUser int
	timeout    time.Duration

	mu           sync.Mutex
	active       int
	activeByUser map[string]int
	released     chan struct{} // closed and replaced on every release
}

func newDownloadLimiter(maxTotal, maxPerUser int, timeout time.Duration) *downloadLimiter {
	return &downloadLimiter{
		maxTotal:     maxTotal,
		maxPerUser:   maxPerUser,
		timeout:      timeout,
		activeByUser: map[string]int{},
		released:     make(chan struct{}),
	}
}

// acquire waits for a free slot. On success the caller must call release once.
func (l *downloadLimiter) acquire(ctx context.Context, userID string) (release func(), err error) {
	timer := time.NewTimer(l.timeout)
	defer timer.Stop()

	for {
		acquired, released := l.tryAcquire(userID)
		if acquired {
			return func() { l.release(userID) }, nil
		}
		select {
		case <-released:
		case <-timer.C:
			return nil, errDownloadsBusy
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

func (l *downloadLimiter) tryAcquire(userID string) (bool, <-chan struct{}) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.active >= l.maxTotal || l.activeByUser[userID] >= l.maxPerUser {
		return false, l.released
	}
	l.active++
	l.activeByUser[userID]++
	return true, nil
}

func (l *downloadLimiter) release(userID string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.active--
	l.activeByUser[userID]--
	if l.activeByUser[userID] == 0 {
		delete(l.activeByUser, userID)
	}
	close(l.released)
	l.released = make(chan struct{})
}
