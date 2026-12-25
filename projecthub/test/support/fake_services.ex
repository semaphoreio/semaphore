defmodule Support.FakeServices do
  alias Support.FakeServices, as: FS

  def github_token, do: "000000000000000000000000000000000000"

  def stub_responses do
    user_response = %InternalApi.User.DescribeResponse{
      status: %InternalApi.ResponseStatus{code: InternalApi.ResponseStatus.Code.value(:OK)},
      user_id: Ecto.UUID.generate(),
      name: "test_user",
      github_token: github_token()
    }

    list_response = %InternalApi.PeriodicScheduler.ListResponse{
      status: %InternalApi.Status{code: Google.Rpc.Code.value(:OK)},
      periodics: []
    }

    FunRegistry.set!(FS.UserService, :describe, user_response)

    FunRegistry.set!(FS.OrganizationService, :describe, fn req, _ ->
      %InternalApi.Organization.DescribeResponse{
        status: %InternalApi.ResponseStatus{code: InternalApi.ResponseStatus.Code.value(:OK)},
        organization: %InternalApi.Organization.Organization{
          org_username: req.org_username,
          org_id: req.org_id
        }
      }
    end)

    FunRegistry.set!(FS.FeatureService, :list_organization_features, fn _req, _ ->
      availability = %InternalApi.Feature.Availability{state: :ENABLED, quantity: 10}

      %InternalApi.Feature.ListOrganizationFeaturesResponse{
        organization_features: [
          %InternalApi.Feature.OrganizationFeature{
            feature: %InternalApi.Feature.Feature{type: "max_projects_in_org"},
            availability: availability
          }
        ]
      }
    end)

    FunRegistry.set!(FS.PeriodicSchedulerService, :list, list_response)

    bulk_upsert_and_prune_response = %InternalApi.PeriodicScheduler.BulkUpsertAndPruneResponse{
      status: %InternalApi.Status{code: Google.Rpc.Code.value(:OK)},
      upserted: [],
      deleted_ids: []
    }

    FunRegistry.set!(
      FS.PeriodicSchedulerService,
      :bulk_upsert_and_prune,
      bulk_upsert_and_prune_response
    )
  end
end
