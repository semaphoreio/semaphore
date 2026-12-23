package quotas

import (
	"context"
	"errors"
	"fmt"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/semaphoreio/semaphore/self_hosted_hub/pkg/config"
	"github.com/semaphoreio/semaphore/self_hosted_hub/pkg/feature"
	"github.com/semaphoreio/semaphore/self_hosted_hub/test/grpcmock"
	"github.com/stretchr/testify/assert"
)

func Test__QuotaClient(t *testing.T) {
	grpcmock.Start()

	provider, err := feature.NewFeatureHubProvider(config.FeatureAPIEndpoint())
	assert.Nil(t, err)

	client, err := NewQuotaClient(provider)
	assert.Nil(t, err)

	t.Run("caches organization quota", func(t *testing.T) {
		orgID := "org1"
		assert.False(t, client.isCached(orgID))

		quota, err := client.GetQuota(orgID)

		assert.Nil(t, err)
		assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 5}, *quota)
		assert.Eventually(t, func() bool { return client.isCached(orgID) }, time.Second, 250*time.Millisecond)
	})

	t.Run("expires organization quota", func(t *testing.T) {
		orgID := "org2"
		assert.False(t, client.isCached(orgID))

		quota, err := client.getQuotaWithTTL(context.Background(), orgID, 5*time.Second)
		assert.Nil(t, err)

		assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 5}, *quota)

		// org is cached
		assert.Eventually(t, func() bool { return client.isCached(orgID) }, time.Second, 250*time.Millisecond)

		// org expires
		assert.Eventually(t, func() bool { return !client.isCached(orgID) }, 10*time.Second, time.Second)
	})

	t.Run("cancellation", func(t *testing.T) {
		os.Setenv("SELF_HOSTED_QUOTAS", "timeout")
		defer func() {
			os.Setenv("SELF_HOSTED_QUOTAS", "")
		}()

		orgID := "org3"
		ctx, cancelFunc := context.WithTimeout(context.Background(), time.Second)
		defer cancelFunc()
		_, err := client.GetQuotaWithContext(ctx, orgID)
		assert.ErrorContains(t, err, "context deadline exceeded")
	})
}

// countingProvider counts the feature lookups per organization.
// If gate is set, every lookup blocks until it is closed.
type countingProvider struct {
	gate     chan struct{}
	quantity uint32
	err      error // guarded by mu
	panics   bool

	mu    sync.Mutex
	calls map[string]int

	// What the lookup context looked like once the gate opened.
	lookupCtxErr      error
	lookupHasDeadline bool
}

func newCountingProvider(quantity uint32) *countingProvider {
	return &countingProvider{quantity: quantity, calls: map[string]int{}}
}

func (p *countingProvider) setErr(err error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.err = err
}

func (p *countingProvider) callsFor(orgID string) int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.calls[orgID]
}

func (p *countingProvider) ListFeatures(orgID string) ([]feature.OrganizationFeature, error) {
	return p.ListFeaturesWithContext(context.Background(), orgID)
}

func (p *countingProvider) ListFeaturesWithContext(ctx context.Context, orgID string) ([]feature.OrganizationFeature, error) {
	p.mu.Lock()
	p.calls[orgID]++
	failure := p.err
	p.mu.Unlock()

	if p.gate != nil {
		<-p.gate
	}

	_, hasDeadline := ctx.Deadline()
	p.mu.Lock()
	p.lookupCtxErr = ctx.Err()
	p.lookupHasDeadline = hasDeadline
	p.mu.Unlock()

	if p.panics {
		panic("feature response without availability")
	}

	if failure != nil {
		return nil, failure
	}

	return []feature.OrganizationFeature{
		{Name: SelfHostedAgentsFeature, State: feature.Enabled, Quantity: p.quantity},
	}, nil
}

type quotaResult struct {
	orgID string
	quota *OrganizationQuota
	err   error
}

// lookupConcurrently starts one lookup per org ID, waits until they are all
// in flight, then releases the provider and collects the results.
func lookupConcurrently(t *testing.T, client *QuotaClient, provider *countingProvider, orgIDs []string) []quotaResult {
	provider.gate = make(chan struct{})

	results := make(chan quotaResult, len(orgIDs))
	var started sync.WaitGroup
	for _, orgID := range orgIDs {
		started.Add(1)
		go func(orgID string) {
			started.Done()
			quota, err := client.GetQuota(orgID)
			results <- quotaResult{orgID: orgID, quota: quota, err: err}
		}(orgID)
	}

	started.Wait()
	time.Sleep(300 * time.Millisecond)
	close(provider.gate)

	var all []quotaResult
	for range orgIDs {
		select {
		case r := <-results:
			all = append(all, r)
		case <-time.After(10 * time.Second):
			t.Fatal("quota lookups did not finish")
		}
	}

	return all
}

func Test__QuotaClientCoalescing(t *testing.T) {
	t.Run("concurrent cold-cache lookups for one org call the feature service once", func(t *testing.T) {
		provider := newCountingProvider(7)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		orgIDs := make([]string, 20)
		for i := range orgIDs {
			orgIDs[i] = "org-same"
		}

		results := lookupConcurrently(t, client, provider, orgIDs)

		assert.Equal(t, 1, provider.callsFor("org-same"))
		for _, r := range results {
			assert.Nil(t, r.err)
			assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 7}, *r.quota)
		}
	})

	t.Run("different orgs are not coalesced", func(t *testing.T) {
		provider := newCountingProvider(4)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		orgIDs := []string{"org-a", "org-a", "org-b", "org-b", "org-c"}
		results := lookupConcurrently(t, client, provider, orgIDs)

		assert.Equal(t, 1, provider.callsFor("org-a"))
		assert.Equal(t, 1, provider.callsFor("org-b"))
		assert.Equal(t, 1, provider.callsFor("org-c"))
		for _, r := range results {
			assert.Nil(t, r.err)
			assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 4}, *r.quota)
		}
	})

	t.Run("an error reaches every waiter and is not cached", func(t *testing.T) {
		provider := newCountingProvider(3)
		provider.setErr(errors.New("feature service unavailable"))
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		orgIDs := []string{"org-err", "org-err", "org-err", "org-err", "org-err"}
		results := lookupConcurrently(t, client, provider, orgIDs)

		assert.Equal(t, 1, provider.callsFor("org-err"))
		for _, r := range results {
			assert.ErrorContains(t, r.err, "feature service unavailable")
			assert.Nil(t, r.quota)
		}
		assert.False(t, client.isCached("org-err"))

		// The next lookup retries instead of replaying the error.
		provider.setErr(nil)
		quota, err := client.GetQuota("org-err")
		assert.Nil(t, err)
		assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 3}, *quota)
		assert.Equal(t, 2, provider.callsFor("org-err"))
	})

	t.Run("a burst right after a shared load hits the cache", func(t *testing.T) {
		provider := newCountingProvider(7)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		orgIDs := []string{}
		for i := 0; i < 50; i++ {
			for j := 0; j < 10; j++ {
				orgIDs = append(orgIDs, fmt.Sprintf("org-burst-%d", i))
			}
		}

		// First burst: one load per org, every caller gets the quota.
		for _, r := range lookupConcurrently(t, client, provider, orgIDs) {
			assert.Nil(t, r.err)
			assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 7}, *r.quota)
		}
		for i := 0; i < 50; i++ {
			assert.Equal(t, 1, provider.callsFor(fmt.Sprintf("org-burst-%d", i)))
		}

		// Second burst, with no wait in between: the cache write of the first
		// load is already visible, so nothing loads again.
		for _, r := range lookupConcurrently(t, client, provider, orgIDs) {
			assert.Nil(t, r.err)
			assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 7}, *r.quota)
		}
		for i := 0; i < 50; i++ {
			assert.Equal(t, 1, provider.callsFor(fmt.Sprintf("org-burst-%d", i)))
		}
	})

	t.Run("back-to-back lookups for one org load once", func(t *testing.T) {
		provider := newCountingProvider(3)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		for i := 0; i < 500; i++ {
			orgID := fmt.Sprintf("org-seq-%d", i)
			for j := 0; j < 2; j++ {
				quota, err := client.GetQuota(orgID)
				assert.Nil(t, err)
				assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 3}, *quota)
			}
			assert.Equal(t, 1, provider.callsFor(orgID))
		}
	})

	t.Run("thousands of distinct orgs fit in the cache", func(t *testing.T) {
		provider := newCountingProvider(2)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		const orgs = 5000
		for i := 0; i < orgs; i++ {
			_, err := client.GetQuota(fmt.Sprintf("org-many-%d", i))
			assert.Nil(t, err)
		}

		cached := 0
		for i := 0; i < orgs; i++ {
			if client.isCached(fmt.Sprintf("org-many-%d", i)) {
				cached++
			}
		}
		assert.Equal(t, orgs, cached)

		// A second pass over every org makes no feature call.
		for i := 0; i < orgs; i++ {
			_, err := client.GetQuota(fmt.Sprintf("org-many-%d", i))
			assert.Nil(t, err)
		}
		for i := 0; i < orgs; i++ {
			assert.Equal(t, 1, provider.callsFor(fmt.Sprintf("org-many-%d", i)))
		}
	})

	t.Run("an expired quota is loaded again", func(t *testing.T) {
		provider := newCountingProvider(4)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		_, err = client.getQuotaWithTTL(context.Background(), "org-ttl", time.Second)
		assert.Nil(t, err)
		_, err = client.getQuotaWithTTL(context.Background(), "org-ttl", time.Second)
		assert.Nil(t, err)
		assert.Equal(t, 1, provider.callsFor("org-ttl"))

		time.Sleep(1500 * time.Millisecond)

		quota, err := client.getQuotaWithTTL(context.Background(), "org-ttl", time.Second)
		assert.Nil(t, err)
		assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 4}, *quota)
		assert.Equal(t, 2, provider.callsFor("org-ttl"))
	})

	t.Run("a warm cache makes no feature call", func(t *testing.T) {
		provider := newCountingProvider(9)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		_, err = client.GetQuota("org-warm")
		assert.Nil(t, err)
		assert.Eventually(t, func() bool { return client.isCached("org-warm") }, time.Second, 50*time.Millisecond)

		for i := 0; i < 10; i++ {
			quota, err := client.GetQuota("org-warm")
			assert.Nil(t, err)
			assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 9}, *quota)
		}

		assert.Equal(t, 1, provider.callsFor("org-warm"))
	})

	t.Run("a cancelled caller stops waiting without failing the others", func(t *testing.T) {
		provider := newCountingProvider(6)
		provider.gate = make(chan struct{})
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		// The cancelled caller starts the shared lookup, so it owns the flight.
		ctx, cancel := context.WithCancel(context.Background())
		leader := make(chan quotaResult, 1)
		go func() {
			quota, err := client.GetQuotaWithContext(ctx, "org-cancel")
			leader <- quotaResult{quota: quota, err: err}
		}()
		assert.Eventually(t, func() bool { return provider.callsFor("org-cancel") == 1 }, time.Second, 10*time.Millisecond)

		results := make(chan quotaResult, 5)
		for i := 0; i < 5; i++ {
			go func() {
				quota, err := client.GetQuota("org-cancel")
				results <- quotaResult{quota: quota, err: err}
			}()
		}
		time.Sleep(200 * time.Millisecond)

		cancel()
		select {
		case r := <-leader:
			assert.ErrorIs(t, r.err, context.Canceled)
			assert.Nil(t, r.quota)
		case <-time.After(2 * time.Second):
			t.Fatal("cancelled caller kept waiting for the shared lookup")
		}

		close(provider.gate)
		for i := 0; i < 5; i++ {
			select {
			case r := <-results:
				assert.Nil(t, r.err)
				assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 6}, *r.quota)
			case <-time.After(10 * time.Second):
				t.Fatal("waiters did not get the quota")
			}
		}

		assert.Equal(t, 1, provider.callsFor("org-cancel"))
		provider.mu.Lock()
		assert.Nil(t, provider.lookupCtxErr)
		assert.True(t, provider.lookupHasDeadline)
		provider.mu.Unlock()
	})

	t.Run("a cancelled waiter does not fail the caller that owns the lookup", func(t *testing.T) {
		provider := newCountingProvider(2)
		provider.gate = make(chan struct{})
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		leader := make(chan quotaResult, 1)
		go func() {
			quota, err := client.GetQuota("org-waiter")
			leader <- quotaResult{quota: quota, err: err}
		}()
		assert.Eventually(t, func() bool { return provider.callsFor("org-waiter") == 1 }, time.Second, 10*time.Millisecond)

		ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
		defer cancel()
		_, err = client.GetQuotaWithContext(ctx, "org-waiter")
		assert.ErrorIs(t, err, context.DeadlineExceeded)

		close(provider.gate)
		select {
		case r := <-leader:
			assert.Nil(t, r.err)
			assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 2}, *r.quota)
		case <-time.After(10 * time.Second):
			t.Fatal("lookup owner did not get the quota")
		}
		assert.Equal(t, 1, provider.callsFor("org-waiter"))
	})

	t.Run("an already cancelled caller makes no feature call", func(t *testing.T) {
		provider := newCountingProvider(1)
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		quota, err := client.GetQuotaWithContext(ctx, "org-gone")
		assert.ErrorIs(t, err, context.Canceled)
		assert.Nil(t, quota)
		assert.Equal(t, 0, provider.callsFor("org-gone"))
	})

	t.Run("a panic in the shared lookup reaches every waiter as an error", func(t *testing.T) {
		provider := newCountingProvider(5)
		provider.panics = true
		client, err := NewQuotaClient(provider)
		assert.Nil(t, err)

		orgIDs := []string{"org-panic", "org-panic", "org-panic", "org-panic"}
		results := lookupConcurrently(t, client, provider, orgIDs)

		assert.Equal(t, 1, provider.callsFor("org-panic"))
		for _, r := range results {
			assert.ErrorContains(t, r.err, "panic: feature response without availability")
			assert.Nil(t, r.quota)
		}
		assert.False(t, client.isCached("org-panic"))

		// The process survived and the next lookup loads again.
		provider.panics = false
		quota, err := client.GetQuota("org-panic")
		assert.Nil(t, err)
		assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 5}, *quota)
		assert.Equal(t, 2, provider.callsFor("org-panic"))
	})

	t.Run("an incomplete self-hosted entry is an error, not quantity 0", func(t *testing.T) {
		client, err := NewQuotaClient(&staticProvider{features: []feature.OrganizationFeature{
			{Name: "other", Incomplete: true},
			{Name: SelfHostedAgentsFeature, State: feature.Hidden, Quantity: 0, Incomplete: true},
		}})
		assert.Nil(t, err)

		quota, err := client.GetQuota("org-incomplete")
		assert.ErrorContains(t, err, "has no availability")
		assert.Nil(t, quota)
		assert.False(t, client.isCached("org-incomplete"))
	})

	t.Run("an incomplete entry for another feature leaves the quota unchanged", func(t *testing.T) {
		client, err := NewQuotaClient(&staticProvider{features: []feature.OrganizationFeature{
			{Name: "other", Incomplete: true},
			{Name: SelfHostedAgentsFeature, State: feature.Enabled, Quantity: 8},
		}})
		assert.Nil(t, err)

		quota, err := client.GetQuota("org-complete")
		assert.Nil(t, err)
		assert.Equal(t, OrganizationQuota{Enabled: true, Quantity: 8}, *quota)
	})
}

type staticProvider struct {
	features []feature.OrganizationFeature
}

func (p *staticProvider) ListFeatures(orgID string) ([]feature.OrganizationFeature, error) {
	return p.ListFeaturesWithContext(context.Background(), orgID)
}

func (p *staticProvider) ListFeaturesWithContext(_ context.Context, _ string) ([]feature.OrganizationFeature, error) {
	return p.features, nil
}
