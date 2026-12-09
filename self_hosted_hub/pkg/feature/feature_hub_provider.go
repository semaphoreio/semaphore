package feature

import (
	"context"
	"errors"
	"fmt"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"

	"github.com/renderedtext/go-watchman"
	pb "github.com/semaphoreio/semaphore/self_hosted_hub/pkg/protos/feature"
)

type FeatureHubProvider struct {
	grpcEndpoint string
}

func NewFeatureHubProvider(grpcEndpoint string) (*FeatureHubProvider, error) {
	if grpcEndpoint == "" {
		return nil, errors.New("FeatureHub configuration is invalid, missing grpc endpoint is not set")
	}
	return &FeatureHubProvider{grpcEndpoint: grpcEndpoint}, nil
}

func (p *FeatureHubProvider) ListFeatures(orgID string) ([]OrganizationFeature, error) {
	return p.ListFeaturesWithContext(context.Background(), orgID)
}

func (p *FeatureHubProvider) ListFeaturesWithContext(ctx context.Context, orgID string) ([]OrganizationFeature, error) {
	defer watchman.Benchmark(time.Now(), "feature_hub.list_organization_features.duration")
	conn, err := grpc.NewClient(p.grpcEndpoint, grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		return nil, err
	}

	defer conn.Close()

	client := pb.NewFeatureServiceClient(conn)
	req := pb.ListOrganizationFeaturesRequest{OrgId: orgID}

	response, err := client.ListOrganizationFeatures(ctx, &req)
	if err != nil {
		_ = watchman.Increment("feature_hub.list_organization_features.failure")
		return nil, err
	}

	organizationFeatures, err := toOrganizationFeatures(response.OrganizationFeatures)
	if err != nil {
		_ = watchman.Increment("feature_hub.list_organization_features.failure")
		return nil, err
	}

	_ = watchman.Increment("feature_hub.list_organization_features.success")
	return organizationFeatures, nil
}

// toOrganizationFeatures never panics on a partial response. An entry
// without a feature can't be named, so it could be any feature, and the whole
// response is rejected. An entry without availability is kept and marked
// Incomplete, so callers don't mistake it for a hidden feature with quantity 0.
func toOrganizationFeatures(orgFeatures []*pb.OrganizationFeature) ([]OrganizationFeature, error) {
	organizationFeatures := make([]OrganizationFeature, 0, len(orgFeatures))
	for i, orgFeature := range orgFeatures {
		if orgFeature.GetFeature() == nil {
			return nil, fmt.Errorf("organization feature %d has no feature", i)
		}

		organizationFeatures = append(organizationFeatures, OrganizationFeature{
			Name:       orgFeature.GetFeature().GetType(),
			Quantity:   orgFeature.GetAvailability().GetQuantity(),
			State:      stateOfFeature(orgFeature),
			Incomplete: orgFeature.GetAvailability() == nil,
		})
	}

	return organizationFeatures, nil
}

func stateOfFeature(orgFeature *pb.OrganizationFeature) State {
	switch orgFeature.GetAvailability().GetState() {
	case pb.Availability_ENABLED:
		return Enabled
	case pb.Availability_HIDDEN:
		return Hidden
	case pb.Availability_ZERO_STATE:
		return ZeroState
	default:
		return Hidden
	}
}
