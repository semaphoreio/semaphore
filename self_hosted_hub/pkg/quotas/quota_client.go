package quotas

import (
	"context"
	"encoding/json"
	"fmt"
	"runtime/debug"
	"time"

	"github.com/dgraph-io/ristretto"
	"github.com/semaphoreio/semaphore/self_hosted_hub/pkg/feature"
	log "github.com/sirupsen/logrus"
	"golang.org/x/sync/singleflight"

	watchman "github.com/renderedtext/go-watchman"
)

const (
	SelfHostedAgentsFeature = "self_hosted_agents"
	CacheKeyCost            = 1

	// A shared lookup runs detached from the callers waiting on it,
	// so it gets its own deadline.
	loadTimeout = 10 * time.Second
)

type QuotaClient struct {
	Cache           *ristretto.Cache
	featureProvider feature.Provider

	// Concurrent cache misses for the same organization share one lookup.
	loads singleflight.Group
}

type OrganizationQuota struct {
	Enabled  bool
	Quantity uint32
}

func NewQuotaClient(featureProvider feature.Provider) (*QuotaClient, error) {

	ristrettoCache, err := ristretto.NewCache(newCacheConfig())
	if err != nil {
		return nil, err
	}

	return &QuotaClient{Cache: ristrettoCache, featureProvider: featureProvider}, nil
}

// newCacheConfig sizes the cache by number of organizations: each org costs
// CacheKeyCost (1), so MaxCost is the number of orgs kept at once.
//
// IgnoreInternalCost matters here. Without it, ristretto adds the size of
// its own per-item struct to every item's cost, and MaxCost=10000 only
// fits about 175 orgs; the rest miss the cache on every lookup.
//
// 10000 orgs is far more than the orgs that run self-hosted agents, so in
// practice nothing is evicted. Measured heap: about 0.7 MB for the empty
// cache (admission counters for NumCounters, recommended at 10x the number
// of items) plus about 240 bytes per org, so about 3 MB when full.
func newCacheConfig() *ristretto.Config {
	return &ristretto.Config{
		NumCounters:        100000,
		MaxCost:            10000,
		BufferItems:        64,
		IgnoreInternalCost: true,
		Metrics:            false,
	}
}

func (c *QuotaClient) GetQuota(orgID string) (*OrganizationQuota, error) {
	return c.getQuotaWithTTL(context.Background(), orgID, 5*time.Minute)
}

func (c *QuotaClient) GetQuotaWithContext(ctx context.Context, orgID string) (*OrganizationQuota, error) {
	return c.getQuotaWithTTL(ctx, orgID, 5*time.Minute)
}

func (c *QuotaClient) getQuotaWithTTL(ctx context.Context, orgID string, ttl time.Duration) (*OrganizationQuota, error) {
	value, found := c.Cache.Get(orgID)
	if found && value != nil {
		var orgQuota = OrganizationQuota{}
		var err error
		if err = json.Unmarshal(value.([]byte), &orgQuota); err == nil {
			return &orgQuota, nil
		}

		// If there's an error unmarshaling the organization quota,
		// we need to load it again, so no return here.
		log.Errorf("Error unmarshaling organization quota for '%s': %v", orgID, err)
	}

	// The lookup is shared by every concurrent caller for this org, so it runs
	// on a context detached from any one of them: a caller that goes away only
	// stops its own wait and never fails the others. Errors from the lookup
	// itself reach every waiter and are never cached, so the next call after
	// a failure loads the quota again.
	if err := ctx.Err(); err != nil {
		return nil, err
	}

	loadCtx := context.WithoutCancel(ctx)
	flight := c.loads.DoChan(orgID, func() (result interface{}, err error) {
		// DoChan re-raises a panic in its own goroutine, where nothing can
		// recover it, so turn it into an error for every waiter here.
		defer func() {
			if r := recover(); r != nil {
				log.Errorf("Panic loading quota for %s: %v\n%s", orgID, r, debug.Stack())
				result, err = nil, fmt.Errorf("loading quota for %s: panic: %v", orgID, r)
			}
		}()

		loadCtx, cancel := context.WithTimeout(loadCtx, loadTimeout)
		defer cancel()
		return c.loadAndCacheQuota(loadCtx, orgID, ttl)
	})

	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case res := <-flight:
		if res.Err != nil {
			return nil, res.Err
		}

		// Every waiter gets its own copy.
		orgQuota := *res.Val.(*OrganizationQuota)
		return &orgQuota, nil
	}
}

func (c *QuotaClient) loadAndCacheQuota(ctx context.Context, orgID string, ttl time.Duration) (*OrganizationQuota, error) {
	log.Infof("Loading quota for organization %s", orgID)
	orgQuota, err := c.loadQuota(ctx, orgID)
	if err != nil {
		_ = watchman.IncrementWithTags("organization.quota.error", []string{orgID})
		log.Errorf("Error loading quota for %s: %v", orgID, err)
		return nil, err
	}

	// If there's an error marshaling the organization quota,
	// we don't store it in the cache and just return it.
	orgQuotaBytes, err := json.Marshal(orgQuota)
	if err != nil {
		log.Errorf("Error marshaling organization quota for %s: %v", orgID, err)
		return orgQuota, nil
	}

	log.Infof("Storing quota for organization %s in cache: %v...", orgID, orgQuota)
	saved := c.Cache.SetWithTTL(orgID, orgQuotaBytes, CacheKeyCost, ttl)

	// Again, if the org quota was not cached, there's nothing we can do,
	// so we just log that and move on.
	if !saved {
		log.Infof("Quota for organization %s not saved in cache.", orgID)
		return orgQuota, nil
	}

	// ristretto applies sets asynchronously. Wait until this one is visible,
	// so callers that arrive after the shared load returns hit the cache
	// instead of starting another load.
	c.Cache.Wait()

	return orgQuota, nil
}

func (c *QuotaClient) loadQuota(ctx context.Context, orgID string) (*OrganizationQuota, error) {
	defer watchman.Benchmark(time.Now(), "organization.quota")

	organizationQuota := &OrganizationQuota{
		Enabled:  false,
		Quantity: 0,
	}

	features, err := c.featureProvider.ListFeaturesWithContext(ctx, orgID)

	if err != nil {
		log.Printf("Error getting features for org %s: %s", orgID, err)
		return nil, err
	}

	for _, organizationFeature := range features {
		if organizationFeature.Name == SelfHostedAgentsFeature {
			// Unknown is not disabled: an error keeps callers on their
			// failure path instead of treating the org as having no quota.
			if organizationFeature.Incomplete {
				return nil, fmt.Errorf("feature %s for org %s has no availability", SelfHostedAgentsFeature, orgID)
			}

			organizationQuota.Enabled = organizationFeature.State == feature.Enabled
			organizationQuota.Quantity = organizationFeature.Quantity
		}
	}

	return organizationQuota, nil
}

/*
 * Note: this is only used in tests.
 *
 * Due to ristretto's eventual consistency approach,
 * SET operations are not immediately reflected in the cache.
 * See: https://dgraph.io/blog/post/introducing-ristretto-high-perf-go-cache/.
 *
 * We use this function in tests to help assert the status of an organization in the cache.
 */
func (c *QuotaClient) isCached(orgID string) bool {
	_, found := c.Cache.Get(orgID)
	return found
}

/*
 * Note: this is only used in tests.
 *
 * During tests, we need a way to clear the cache
 * to make a quota change is picked up by this client.
 */
func (c *QuotaClient) Clear(orgID string) {
	c.Cache.Del(orgID)
}
