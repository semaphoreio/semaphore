package jobs

import (
	"context"
	"errors"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/semaphoreio/semaphore/mcp_server/pkg/logging"
)

const (
	downloadsPerPodEnv  = "MCP_LOG_DOWNLOADS_PER_POD"
	downloadsPerUserEnv = "MCP_LOG_DOWNLOADS_PER_USER"
	downloadSlotTimeout = 10 * time.Second
)

// Defaults for one replica; divide them when running more, as each pod counts on its own.
// Load-tested with 16 MB logs, the largest loghub2 keeps. One loghub2 replica
// (800Mi) peaked at 410Mi with 4 parallel downloads, 735Mi with 8, and was OOM-killed with 12.
const (
	defaultDownloadsPerPod  = 4
	defaultDownloadsPerUser = 2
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
	waiting      []*downloadWaiter
}

type downloadWaiter struct {
	userID  string
	granted chan struct{}
}

func newDownloadLimiter(maxTotal, maxPerUser int, timeout time.Duration) *downloadLimiter {
	return &downloadLimiter{
		maxTotal:     maxTotal,
		maxPerUser:   maxPerUser,
		timeout:      timeout,
		activeByUser: map[string]int{},
	}
}

func newDownloadLimiterFromEnv() *downloadLimiter {
	perPod := positiveIntFromEnv(downloadsPerPodEnv, defaultDownloadsPerPod)
	perUser := min(positiveIntFromEnv(downloadsPerUserEnv, defaultDownloadsPerUser), perPod)
	return newDownloadLimiter(perPod, perUser, downloadSlotTimeout)
}

func positiveIntFromEnv(key string, def int) int {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return def
	}
	value, err := strconv.Atoi(raw)
	if err != nil || value < 1 {
		logging.ForComponent("config").
			WithField("key", key).
			WithField("default", def).
			Warn("value must be a positive integer, using the default")
		return def
	}
	return value
}

// acquire waits for a free slot, first come first served among users below
// their limit. On success the caller must call release once.
func (l *downloadLimiter) acquire(ctx context.Context, userID string) (release func(), err error) {
	release = func() { l.release(userID) }

	l.mu.Lock()
	if l.hasSlotFor(userID) {
		l.take(userID)
		l.mu.Unlock()
		return release, nil
	}
	waiter := &downloadWaiter{userID: userID, granted: make(chan struct{})}
	l.waiting = append(l.waiting, waiter)
	l.mu.Unlock()

	timer := time.NewTimer(l.timeout)
	defer timer.Stop()

	select {
	case <-waiter.granted:
		return release, nil
	case <-timer.C:
		err = errDownloadsBusy
	case <-ctx.Done():
		err = ctx.Err()
	}
	if l.stopWaiting(waiter) {
		return nil, err
	}
	// The slot was granted while giving up, so use it.
	return release, nil
}

func (l *downloadLimiter) stopWaiting(waiter *downloadWaiter) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	index := slices.Index(l.waiting, waiter)
	if index < 0 {
		return false
	}
	l.waiting = slices.Delete(l.waiting, index, index+1)
	return true
}

func (l *downloadLimiter) release(userID string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.active--
	l.activeByUser[userID]--
	if l.activeByUser[userID] == 0 {
		delete(l.activeByUser, userID)
	}
	l.waiting = slices.DeleteFunc(l.waiting, func(waiter *downloadWaiter) bool {
		if !l.hasSlotFor(waiter.userID) {
			return false
		}
		l.take(waiter.userID)
		close(waiter.granted)
		return true
	})
}

func (l *downloadLimiter) hasSlotFor(userID string) bool {
	return l.active < l.maxTotal && l.activeByUser[userID] < l.maxPerUser
}

func (l *downloadLimiter) take(userID string) {
	l.active++
	l.activeByUser[userID]++
}
