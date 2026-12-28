defmodule Test.Support.Mocks.FeatureServer do
  @moduledoc """
  Test mock for the Feature (FeatureHub) gRPC service.

  Returns the `sparse_checkout_init_job` and `job_level_partial_rerun`
  features as ENABLED for every organization, so tests can exercise the
  optimized checkout branch and the job-level copy partition branch.
  """

  use GRPC.Server, service: InternalApi.Feature.FeatureService.Service, codecs: [Plumber.Grpc.Messages]

  alias Plumber.Proto
  alias InternalApi.Feature.{
    ListOrganizationFeaturesResponse,
    OrganizationFeature,
    Feature,
    Availability
  }

  def list_organization_features(_request, _stream) do
    Proto.new(
      ListOrganizationFeaturesResponse,
      organization_features: [
        Proto.new(
          OrganizationFeature,
          feature:
            Proto.new(
              Feature,
              type: "sparse_checkout_init_job",
              name: "sparse_checkout_init_job"
            ),
          availability: Proto.new(Availability, state: Availability.State.value(:ENABLED), quantity: 1)
        ),
        Proto.new(
          OrganizationFeature,
          feature:
            Proto.new(
              Feature,
              type: "job_level_partial_rerun",
              name: "job_level_partial_rerun"
            ),
          availability: Proto.new(Availability, state: Availability.State.value(:ENABLED), quantity: 1)
        )
      ]
    )
  end
end
