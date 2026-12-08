package feature

import (
	"testing"

	"github.com/semaphoreio/semaphore/self_hosted_hub/pkg/config"
	pb "github.com/semaphoreio/semaphore/self_hosted_hub/pkg/protos/feature"
	"github.com/semaphoreio/semaphore/self_hosted_hub/test/grpcmock"
	"github.com/stretchr/testify/assert"
)

func Test__FeatureHubProvider(t *testing.T) {
	grpcmock.Start()

	t.Run("fetches feature configuration from featurehub", func(t *testing.T) {
		provider, err := NewFeatureHubProvider(config.FeatureAPIEndpoint())

		assert.Nil(t, err)

		orgID := "org1"
		features, err := provider.ListFeatures(orgID)

		assert.Nil(t, err)
		assert.Equal(t, []OrganizationFeature{
			{Name: "self_hosted_agents", State: Enabled, Quantity: 0x5},
		}, features)
	})
}

func Test__ToOrganizationFeatures(t *testing.T) {
	t.Run("maps complete entries", func(t *testing.T) {
		features := toOrganizationFeatures([]*pb.OrganizationFeature{
			{
				Feature:      &pb.Feature{Type: "self_hosted_agents"},
				Availability: &pb.Availability{State: pb.Availability_ENABLED, Quantity: 3},
			},
			{
				Feature:      &pb.Feature{Type: "other"},
				Availability: &pb.Availability{State: pb.Availability_ZERO_STATE, Quantity: 1},
			},
		})

		assert.Equal(t, []OrganizationFeature{
			{Name: "self_hosted_agents", State: Enabled, Quantity: 3},
			{Name: "other", State: ZeroState, Quantity: 1},
		}, features)
	})

	t.Run("nil feature or availability does not panic", func(t *testing.T) {
		features := toOrganizationFeatures([]*pb.OrganizationFeature{
			nil,
			{Availability: &pb.Availability{State: pb.Availability_ENABLED, Quantity: 9}},
			{Feature: &pb.Feature{Type: "self_hosted_agents"}},
		})

		assert.Equal(t, []OrganizationFeature{
			{Name: "self_hosted_agents", State: Hidden, Quantity: 0},
		}, features)
	})
}
