package feature

import "context"

type Provider interface {
	ListFeatures(orgId string) ([]OrganizationFeature, error)
	ListFeaturesWithContext(ctx context.Context, orgId string) ([]OrganizationFeature, error)
}

type State int

const (
	Enabled   State = 0
	Hidden    State = 1
	ZeroState State = 2
)

type OrganizationFeature struct {
	Name     string
	State    State
	Quantity uint32

	// Incomplete is set when the entry came without availability, so State
	// and Quantity are unknown, not hidden or 0.
	Incomplete bool
}
