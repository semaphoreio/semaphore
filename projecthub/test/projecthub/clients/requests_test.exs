defmodule Projecthub.Clients.RequestsTest do
  @moduledoc """
  What the clients send to the other services.
  """
  use Projecthub.DataCase

  alias InternalApi.Projecthub.Project.Spec.Repository.{Status, Whitelist}
  alias InternalApi.{Artifacthub, Feature, Organization, PeriodicScheduler, RBAC, Repository, User}
  alias PeriodicScheduler.BulkUpsertAndPruneRequest.PeriodicDefinition
  alias PeriodicScheduler.Periodic
  alias Projecthub.Models
  alias Projecthub.RepositoryHubClient
  alias Support.RawService

  describe "the repository hub" do
    setup do
      RawService.use_address(:repositoryhub_grpc_endpoint, RawService.start(fn _name, _request -> {:ok, ""} end))
    end

    test "gets all details of a new repository" do
      create(%{
        integration_type: :GITHUB_APP,
        commit_status: %Status{pipeline_files: [%Status.PipelineFile{path: "a.yml", level: :PIPELINE}]},
        whitelist: %Whitelist{branches: ["master", "/feature-*/"], tags: ["v1"]}
      })

      assert request("Create", Repository.CreateRequest) == %Repository.CreateRequest{
               project_id: "p",
               user_id: "u",
               pipeline_file: "a.yml",
               repository_url: "git@github.com:a/b.git",
               request_id: "r",
               only_public: true,
               integration_type: :GITHUB_APP,
               commit_status: %Status{pipeline_files: [%Status.PipelineFile{path: "a.yml", level: :PIPELINE}]},
               whitelist: %Whitelist{branches: ["master", "/feature-*/"], tags: ["v1"]}
             }
    end

    test "gets no settings when there are none" do
      create(%{integration_type: 2, commit_status: nil, whitelist: nil})

      assert %Repository.CreateRequest{integration_type: :BITBUCKET, commit_status: nil, whitelist: nil} =
               request("Create", Repository.CreateRequest)
    end

    test "gets the changes of a repository together with what stays" do
      repository = %Models.Repository{
        id: "r",
        url: "git@github.com:a/b.git",
        pipeline_file: "a.yml",
        commit_status: %Status{pipeline_files: [%Status.PipelineFile{path: "a.yml"}]},
        whitelist: %Whitelist{branches: ["master"]},
        integration_type: :GITHUB_OAUTH_TOKEN
      }

      Models.Repository.update(repository, %{integration_type: 1, user_id: "u"})

      Models.Repository.update(repository, %{
        url: "git@github.com:a/c.git",
        name: "c",
        owner: "a",
        whitelist: nil,
        commit_status: nil
      })

      assert request("Update", Repository.UpdateRequest) == %Repository.UpdateRequest{
               repository_id: "r",
               url: "git@github.com:a/b.git",
               pipeline_file: "a.yml",
               integration_type: :GITHUB_APP,
               commit_status: %Status{pipeline_files: [%Status.PipelineFile{path: "a.yml", level: :BLOCK}]},
               whitelist: %Whitelist{branches: ["master"]},
               user_id: "u"
             }

      assert request("Update", Repository.UpdateRequest) == %Repository.UpdateRequest{
               repository_id: "r",
               url: "git@github.com:a/c.git",
               pipeline_file: "a.yml",
               integration_type: :GITHUB_OAUTH_TOKEN
             }
    end

    test "gets a request that was already built as it is" do
      RepositoryHubClient.describe_many(%Repository.DescribeManyRequest{project_ids: ["p"], repository_ids: ["r"]})

      assert request("DescribeMany", Repository.DescribeManyRequest) ==
               %Repository.DescribeManyRequest{project_ids: ["p"], repository_ids: ["r"]}
    end

    test "gets the id of the repository" do
      calls = [
        {"CheckDeployKey", Repository.CheckDeployKeyRequest, &RepositoryHubClient.check_deploy_key/1},
        {"RegenerateDeployKey", Repository.RegenerateDeployKeyRequest, &RepositoryHubClient.regenerate_deploy_key/1},
        {"CheckWebhook", Repository.CheckWebhookRequest, &RepositoryHubClient.check_webhook/1},
        {"RegenerateWebhook", Repository.RegenerateWebhookRequest, &RepositoryHubClient.regenerate_webhook/1},
        {"RegenerateWebhookSecret", Repository.RegenerateWebhookSecretRequest,
         &RepositoryHubClient.regenerate_webhook_secret/1},
        {"Describe", Repository.DescribeRequest, &RepositoryHubClient.describe/1},
        {"Delete", Repository.DeleteRequest, &RepositoryHubClient.delete/1},
        {"ClearExternalData", Repository.ClearExternalDataRequest, &RepositoryHubClient.clear_external_data/1}
      ]

      for {name, module, call} <- calls do
        assert {:ok, _response} = call.(%{repository_id: "r"})
        assert request(name, module) == struct(module, repository_id: "r")
      end
    end

    test "gets the address and the kind of integration" do
      RepositoryHubClient.fork(%{user_id: "u", url: "a/b", integration_type: :GITHUB_APP})
      RepositoryHubClient.describe_remote_repository(%{user_id: "u", url: "a/b", integration_type: :GITLAB})

      assert request("Fork", Repository.ForkRequest) ==
               %Repository.ForkRequest{user_id: "u", url: "a/b", integration_type: :GITHUB_APP}

      assert request("DescribeRemoteRepository", Repository.DescribeRemoteRepositoryRequest) ==
               %Repository.DescribeRemoteRepositoryRequest{user_id: "u", url: "a/b", integration_type: :GITLAB}
    end

    test "is asked for fifty projects at a time" do
      ids = Enum.map(1..120, &"p#{&1}")
      assert Models.Repository.find_for_project_ids(ids) == []

      asked = for _ <- 1..3, do: request("DescribeMany", Repository.DescribeManyRequest).project_ids
      assert asked |> Enum.map(&length/1) |> Enum.sort() == [20, 50, 50]
      assert asked |> Enum.concat() |> Enum.sort() == Enum.sort(ids)
    end
  end

  test "the analysis asks for files of the default branch" do
    RawService.use_address(:repohub_grpc_endpoint, RawService.start(fn _name, _request -> {:ok, ""} end))
    assert {:ok, _report} = Projecthub.Analysis.run(%{id: "r"})

    assert %Repository.GetFilesRequest{repository_id: "r", include_content: false} =
             request = request("GetFiles", Repository.GetFilesRequest)

    assert request.revision == %Repository.Revision{reference: "master"}

    assert Enum.map(request.selectors, &{&1.glob, &1.content_regex}) == [
             {".semaphore/**/*", ""},
             {"Gemfile", ""},
             {"Gemfile.lock", ""},
             {"package.json", ""},
             {"go.mod", ""},
             {"go.sum", ""},
             {"requirements.txt", ""},
             {"Dockerfile", ""},
             {"docker-compose.yml", ""}
           ]
  end

  test "roles are looked up in the organization and given for the project" do
    roles = %RBAC.ListRolesResponse{
      roles: [%RBAC.Role{id: "1", name: "Reader"}, %RBAC.Role{id: "2", name: "Admin"}]
    }

    RawService.use_address(
      :rbac_grpc_endpoint,
      RawService.start(fn
        "ListRoles", _request -> {:ok, RBAC.ListRolesResponse.encode(roles)}
        "AssignRole", _request -> {:ok, ""}
      end)
    )

    assert Projecthub.RbacClient.assign_role("u", "o", "p", "Admin") == :ok

    assert request("ListRoles", RBAC.ListRolesRequest) == %RBAC.ListRolesRequest{org_id: "o", scope: :SCOPE_PROJECT}

    assert request("AssignRole", RBAC.AssignRoleRequest) == %RBAC.AssignRoleRequest{
             role_assignment: %RBAC.RoleAssignment{
               role_id: "2",
               org_id: "o",
               project_id: "p",
               subject: %RBAC.Subject{subject_id: "u"}
             }
           }
  end

  test "users, organizations, features, artifacts and caches" do
    ok = %InternalApi.ResponseStatus{code: :OK}

    address =
      RawService.start(fn
        "Describe", <<18, _rest::binary>> ->
          {:ok, User.DescribeResponse.encode(%User.DescribeResponse{status: ok, user_id: "u", name: "Ann"})}

        "Describe", _request ->
          organization = %Organization.Organization{org_id: "o", org_username: "acme", open_source: true}

          {:ok,
           Organization.DescribeResponse.encode(%Organization.DescribeResponse{status: ok, organization: organization})}

        _name, _request ->
          {:ok, ""}
      end)

    for key <- [:user, :organization, :feature, :artifacthub, :cache],
        do: RawService.use_address(:"#{key}_grpc_endpoint", address)

    assert %Models.User{id: "u", name: "Ann", service_account?: false} = Models.User.find("u")
    assert request("Describe", User.DescribeRequest) == %User.DescribeRequest{user_id: "u"}

    assert Models.Organization.find("o") == %Models.Organization{id: "o", username: "acme", open_source: true}

    assert request("Describe", Organization.DescribeRequest) ==
             %Organization.DescribeRequest{org_id: "o", include_quotas: true}

    assert {:ok, _response} = Projecthub.FeatureHubClient.list_organization_features(%{org_id: "o"})

    assert request("ListOrganizationFeatures", Feature.ListOrganizationFeaturesRequest) ==
             %Feature.ListOrganizationFeaturesRequest{org_id: "o"}

    assert {:ok, _response} = Projecthub.FeatureHubClient.list_features(%{})
    assert request("ListFeatures", Feature.ListFeaturesRequest) == %Feature.ListFeaturesRequest{}

    Projecthub.Artifact.destroy("a", "p")
    assert request("Destroy", Artifacthub.DestroyRequest) == %Artifacthub.DestroyRequest{artifact_id: "a"}

    Projecthub.Cache.destroy("c", "p")
    assert request("Destroy", InternalApi.Cache.DestroyRequest) == %InternalApi.Cache.DestroyRequest{cache_id: "c"}
  end

  describe "the scheduler" do
    setup do
      ok = %InternalApi.Status{code: :OK}

      RawService.use_address(
        :periodic_scheduler_grpc_endpoint,
        RawService.start(fn
          "BulkUpsertAndPrune", _request ->
            {:ok,
             PeriodicScheduler.BulkUpsertAndPruneResponse.encode(%PeriodicScheduler.BulkUpsertAndPruneResponse{
               status: ok,
               upserted: [%Periodic{id: "1"}],
               deleted_ids: ["2"]
             })}

          "List", _request ->
            {:ok,
             PeriodicScheduler.ListResponse.encode(%PeriodicScheduler.ListResponse{
               status: ok,
               periodics: [%Periodic{id: "1", name: "daily", skip_manual_run_notifications: true}]
             })}

          "Delete", _request ->
            {:ok, PeriodicScheduler.DeleteResponse.encode(%PeriodicScheduler.DeleteResponse{status: ok})}
        end)
      )
    end

    test "gets all tasks of a project at once" do
      project = %Models.Project{id: "p", organization_id: "o", name: "project"}

      tasks = [
        %InternalApi.Projecthub.Project.Spec.Task{
          id: "1",
          name: "daily",
          description: "every day",
          branch: "master",
          at: "0 0 * * *",
          pipeline_file: "a.yml",
          status: :STATUS_INACTIVE,
          recurring: true,
          skip_manual_run_notifications: true,
          parameters: [
            %InternalApi.Projecthub.Project.Spec.Task.Parameter{
              name: "A",
              required: true,
              description: "first",
              default_value: "1",
              options: ["1", "2"]
            }
          ]
        },
        %InternalApi.Projecthub.Project.Spec.Task{branch: "refs/tags/v1"}
      ]

      assert Models.PeriodicTask.update_all(project, Models.PeriodicTask.construct(tasks, "project"), "u") ==
               {:ok, upserted: ["1"], deleted: ["2"]}

      assert request("BulkUpsertAndPrune", PeriodicScheduler.BulkUpsertAndPruneRequest) ==
               %PeriodicScheduler.BulkUpsertAndPruneRequest{
                 organization_id: "o",
                 project_id: "p",
                 requester_id: "u",
                 periodics: [
                   %PeriodicDefinition{
                     id: "1",
                     name: "daily",
                     description: "every day",
                     recurring: true,
                     reference: "refs/heads/master",
                     at: "0 0 * * *",
                     pipeline_file: "a.yml",
                     state: :PAUSED,
                     skip_manual_run_notifications: true,
                     parameters: [
                       %Periodic.Parameter{
                         name: "A",
                         required: true,
                         description: "first",
                         default_value: "1",
                         options: ["1", "2"]
                       }
                     ]
                   },
                   %PeriodicDefinition{reference: "refs/tags/v1", state: :UNCHANGED}
                 ]
               }
    end

    test "gets all schedulers of a project at once, with the settings it has stored" do
      project = %Models.Project{id: "p", organization_id: "o", name: "project"}
      schedulers = [%Models.Scheduler{id: "1", name: "daily", branch: "master", at: "@daily", status: :STATUS_ACTIVE}]

      assert Projecthub.Schedulers.update(project, schedulers, "u") == {:ok, nil}

      assert request("List", PeriodicScheduler.ListRequest) ==
               %PeriodicScheduler.ListRequest{project_id: "p", page: 1, page_size: 500}

      assert request("BulkUpsertAndPrune", PeriodicScheduler.BulkUpsertAndPruneRequest).periodics == [
               %PeriodicDefinition{
                 id: "1",
                 name: "daily",
                 recurring: true,
                 reference: "refs/heads/master",
                 at: "@daily",
                 state: :ACTIVE,
                 skip_manual_run_notifications: true
               }
             ]
    end

    test "is asked to delete each scheduler of a deleted project" do
      assert Projecthub.Schedulers.delete_all(%Models.Project{id: "p"}, "u") == {:ok, nil}

      assert request("Delete", PeriodicScheduler.DeleteRequest) == %PeriodicScheduler.DeleteRequest{
               id: "1",
               requester: "u"
             }
    end
  end

  defp create(params) do
    Models.Repository.create(
      Map.merge(
        %{
          project_id: "p",
          user_id: "u",
          pipeline_file: "a.yml",
          repository_url: "git@github.com:a/b.git",
          request_id: "r",
          only_public: true
        },
        params
      )
    )
  end

  defp request(name, module) do
    assert_receive {:request, ^name, request, _headers}, 2_000
    module.decode(request)
  end
end
