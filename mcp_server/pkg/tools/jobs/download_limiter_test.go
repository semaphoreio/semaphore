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

func TestDownloadLimiterFromEnv(t *testing.T) {
	testCases := []struct {
		name        string
		perPod      string
		perUser     string
		wantPerPod  int
		wantPerUser int
	}{
		{name: "defaults", wantPerPod: 4, wantPerUser: 2},
		{name: "configured", perPod: "2", perUser: "1", wantPerPod: 2, wantPerUser: 1},
		{name: "userLimitNeverAbovePodLimit", perPod: "1", wantPerPod: 1, wantPerUser: 1},
		{name: "notANumber", perPod: "many", perUser: "1.5", wantPerPod: 4, wantPerUser: 2},
		{name: "zeroWouldBlockEveryDownload", perPod: "0", perUser: "-1", wantPerPod: 4, wantPerUser: 2},
	}

	for _, tc := range testCases {
		t.Run(tc.name, func(t *testing.T) {
			t.Setenv("MCP_LOG_DOWNLOADS_PER_POD", tc.perPod)
			t.Setenv("MCP_LOG_DOWNLOADS_PER_USER", tc.perUser)

			limiter := newDownloadLimiterFromEnv()

			assert.Equal(t, tc.wantPerPod, limiter.maxTotal)
			assert.Equal(t, tc.wantPerUser, limiter.maxPerUser)
		})
	}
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
