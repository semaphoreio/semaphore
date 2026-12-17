package agentsync

import (
	"context"
	"testing"

	"github.com/semaphoreio/semaphore/self_hosted_hub/pkg/database"
	"github.com/semaphoreio/semaphore/self_hosted_hub/pkg/feature"
	models "github.com/semaphoreio/semaphore/self_hosted_hub/pkg/models"
	"github.com/semaphoreio/semaphore/self_hosted_hub/pkg/quotas"
	"github.com/stretchr/testify/require"
)

type fixedProvider struct {
	features []feature.OrganizationFeature
}

func (p *fixedProvider) ListFeatures(orgID string) ([]feature.OrganizationFeature, error) {
	return p.ListFeaturesWithContext(context.Background(), orgID)
}

func (p *fixedProvider) ListFeaturesWithContext(_ context.Context, _ string) ([]feature.OrganizationFeature, error) {
	return p.features, nil
}

func Test__HasEnoughQuota(t *testing.T) {
	agent := &models.Agent{OrganizationID: database.UUID()}

	t.Run("an incomplete self-hosted entry keeps the agent", func(t *testing.T) {
		client, err := quotas.NewQuotaClient(&fixedProvider{features: []feature.OrganizationFeature{
			{Name: quotas.SelfHostedAgentsFeature, State: feature.Hidden, Quantity: 0, Incomplete: true},
		}})
		require.NoError(t, err)

		// The agent counter is never reached on this path.
		require.True(t, hasEnoughQuota(context.Background(), client, nil, agent))
	})

	t.Run("a complete disabled entry still disables the agent", func(t *testing.T) {
		client, err := quotas.NewQuotaClient(&fixedProvider{features: []feature.OrganizationFeature{
			{Name: quotas.SelfHostedAgentsFeature, State: feature.Hidden, Quantity: 0},
		}})
		require.NoError(t, err)

		require.False(t, hasEnoughQuota(context.Background(), client, nil, agent))
	})
}
