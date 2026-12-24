package jobs

import (
	"context"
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
