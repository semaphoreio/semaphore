package jobs

import (
	"context"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestDownloadLimiterRejectsUserAtLimitWithoutBlockingOthers(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		limiter := newDownloadLimiter(3, 1, time.Second)
		_, err := limiter.acquire(context.Background(), "alice")
		require.NoError(t, err)

		start := time.Now()
		_, err = limiter.acquire(context.Background(), "alice")
		require.ErrorIs(t, err, errDownloadsBusy)
		assert.Equal(t, time.Second, time.Since(start))

		_, err = limiter.acquire(context.Background(), "bob")
		require.NoError(t, err)
	})
}

func TestDownloadLimiterRejectsWhenPodIsFull(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		limiter := newDownloadLimiter(1, 1, time.Second)
		_, err := limiter.acquire(context.Background(), "alice")
		require.NoError(t, err)

		_, err = limiter.acquire(context.Background(), "bob")
		require.ErrorIs(t, err, errDownloadsBusy)
	})
}

func TestDownloadLimiterWakesWaiterOnRelease(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		limiter := newDownloadLimiter(1, 1, time.Minute)
		release, err := limiter.acquire(context.Background(), "alice")
		require.NoError(t, err)

		start := time.Now()
		time.AfterFunc(time.Second, release)
		releaseBob, err := limiter.acquire(context.Background(), "bob")
		require.NoError(t, err)
		assert.Equal(t, time.Second, time.Since(start))

		releaseBob()
		assert.Empty(t, limiter.activeByUser)
		assert.Zero(t, limiter.active)
	})
}

func TestDownloadLimiterStopsWaitingWhenRequestIsCanceled(t *testing.T) {
	limiter := newDownloadLimiter(1, 1, time.Minute)
	_, err := limiter.acquire(context.Background(), "alice")
	require.NoError(t, err)

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err = limiter.acquire(ctx, "alice")
	require.ErrorIs(t, err, context.Canceled)
}

func TestDownloadLimiterServesWaitersInOrder(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		limiter := newDownloadLimiter(1, 1, time.Minute)
		release, err := limiter.acquire(context.Background(), "alice")
		require.NoError(t, err)

		var served []string
		var wg sync.WaitGroup
		wait := func(user string) {
			wg.Go(func() {
				release, err := limiter.acquire(context.Background(), user)
				if assert.NoError(t, err) {
					served = append(served, user)
					release()
				}
			})
			synctest.Wait()
		}
		wait("bob")
		wait("carol")

		release()
		releaseAgain, err := limiter.acquire(context.Background(), "alice")
		require.NoError(t, err)
		served = append(served, "alice")
		releaseAgain()
		wg.Wait()

		assert.Equal(t, []string{"bob", "carol", "alice"}, served)
	})
}

func TestDownloadLimiterSkipsWaitersWhoseUserIsAtLimit(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		limiter := newDownloadLimiter(2, 1, time.Second)
		releaseAlice, err := limiter.acquire(context.Background(), "alice")
		require.NoError(t, err)
		releaseBob, err := limiter.acquire(context.Background(), "bob")
		require.NoError(t, err)

		var aliceErr, carolErr error
		var wg sync.WaitGroup
		wg.Go(func() { _, aliceErr = limiter.acquire(context.Background(), "alice") })
		synctest.Wait()
		wg.Go(func() { _, carolErr = limiter.acquire(context.Background(), "carol") })
		synctest.Wait()

		releaseBob()
		wg.Wait()
		assert.ErrorIs(t, aliceErr, errDownloadsBusy)
		assert.NoError(t, carolErr)
		assert.Empty(t, limiter.waiting)
		releaseAlice()
	})
}
