package feature

import (
	"context"
	"errors"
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

	organizationFeatures := toOrganizationFeatures(response.OrganizationFeatures)

	_ = watchman.Increment("feature_hub.list_organization_features.success")
	return organizationFeatures, nil
}

// toOrganizationFeatures skips entries without a feature and treats a
// missing availability as hidden with quantity 0, so a partial response
// can never panic.
func toOrganizationFeatures(orgFeatures []*pb.OrganizationFeature) []OrganizationFeature {
	organizationFeatures := make([]OrganizationFeature, 0, len(orgFeatures))
	for _, orgFeature := range orgFeatures {
		if orgFeature.GetFeature() == nil {
			continue
		}

		organizationFeatures = append(organizationFeatures, OrganizationFeature{
			Name:     orgFeature.GetFeature().GetType(),
			Quantity: orgFeature.GetAvailability().GetQuantity(),
			State:    stateOfFeature(orgFeature),
		})
	}

	return organizationFeatures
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
