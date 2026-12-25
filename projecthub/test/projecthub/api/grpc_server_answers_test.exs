defmodule Projecthub.Api.GrpcServerAnswersTest do
  @moduledoc """
  Calls that go through to the repository hub, and what the callers get when that fails.
  """
  use Projecthub.DataCase

  alias InternalApi.Projecthub
  alias InternalApi.Projecthub.ProjectService.Stub
  alias InternalApi.Projecthub.ResponseMeta
  alias InternalApi.Repository
  alias Projecthub.Project.Spec
  alias Projecthub.Project.Status
  alias Support.RawService

  @not_found GRPC.Status.not_found()
  @failed GRPC.Status.failed_precondition()

  @calls [
    check_deploy_key: Projecthub.CheckDeployKeyRequest,
    regenerate_deploy_key: Projecthub.RegenerateDeployKeyRequest,
    check_webhook: Projecthub.CheckWebhookRequest,
    regenerate_webhook: Projecthub.RegenerateWebhookRequest,
    regenerate_webhook_secret: Projecthub.RegenerateWebhookSecretRequest,
    change_project_owner: Projecthub.ChangeProjectOwnerRequest,
    github_app_switch: Projecthub.GithubAppSwitchRequest,
    finish_onboarding: Projecthub.FinishOnboardingRequest
  ]

  setup do
    Support.FakeServices.stub_responses()
    {:ok, project} = Support.Factories.Project.create()
    %{project: project}
  end

  test "users gives an empty list" do
    assert {:ok, response} = call(:users, %Projecthub.UsersRequest{id: "whatever", metadata: meta()})
    assert response == %Projecthub.UsersResponse{metadata: ok(), users: []}
  end

  describe "deploy keys" do
    @key %Repository.DeployKey{
      title: "key",
      fingerprint: "ab:cd",
      public_key: "ssh-rsa AAA",
      created_at: %Google.Protobuf.Timestamp{seconds: 1_700_000_000, nanos: 5}
    }

    test "are checked", %{project: project} do
      repository_hub(project, %{
        "CheckDeployKey" =>
          {:ok, Repository.CheckDeployKeyResponse.encode(%Repository.CheckDeployKeyResponse{deploy_key: @key})}
      })

      assert {:ok, response} = call(:check_deploy_key, project)

      assert response == %Projecthub.CheckDeployKeyResponse{
               metadata: ok(),
               deploy_key: %Projecthub.CheckDeployKeyResponse.DeployKey{
                 title: "key",
                 fingerprint: "ab:cd",
                 public_key: "ssh-rsa AAA",
                 created_at: %Google.Protobuf.Timestamp{seconds: 1_700_000_000, nanos: 5}
               }
             }
    end

    test "are made again, and the public part isn't told", %{project: project} do
      repository_hub(project, %{
        "RegenerateDeployKey" =>
          {:ok,
           Repository.RegenerateDeployKeyResponse.encode(%Repository.RegenerateDeployKeyResponse{deploy_key: @key})}
      })

      assert {:ok, response} = call(:regenerate_deploy_key, project)

      assert response == %Projecthub.RegenerateDeployKeyResponse{
               metadata: ok(),
               deploy_key: %Projecthub.RegenerateDeployKeyResponse.DeployKey{
                 title: "key",
                 fingerprint: "ab:cd",
                 created_at: %Google.Protobuf.Timestamp{seconds: 1_700_000_000, nanos: 5}
               }
             }
    end

    test "can be without a date", %{project: project} do
      key = %{@key | created_at: nil}

      repository_hub(project, %{
        "CheckDeployKey" =>
          {:ok, Repository.CheckDeployKeyResponse.encode(%Repository.CheckDeployKeyResponse{deploy_key: key})}
      })

      assert {:ok, %{deploy_key: %{title: "key", created_at: nil}}} = call(:check_deploy_key, project)
    end
  end

  test "webhooks are checked and made again", %{project: project} do
    webhook = %Repository.Webhook{url: "https://example.com/hook"}

    repository_hub(project, %{
      "CheckWebhook" =>
        {:ok, Repository.CheckWebhookResponse.encode(%Repository.CheckWebhookResponse{webhook: webhook})},
      "RegenerateWebhook" =>
        {:ok, Repository.RegenerateWebhookResponse.encode(%Repository.RegenerateWebhookResponse{webhook: webhook})},
      "RegenerateWebhookSecret" =>
        {:ok,
         Repository.RegenerateWebhookSecretResponse.encode(%Repository.RegenerateWebhookSecretResponse{
           secret: "made up"
         })}
    })

    webhook = %Projecthub.Webhook{url: "https://example.com/hook"}

    assert call(:check_webhook, project) == {:ok, %Projecthub.CheckWebhookResponse{metadata: ok(), webhook: webhook}}

    assert call(:regenerate_webhook, project) ==
             {:ok, %Projecthub.RegenerateWebhookResponse{metadata: ok(), webhook: webhook}}

    assert call(:regenerate_webhook_secret, project) ==
             {:ok, %Projecthub.RegenerateWebhookSecretResponse{metadata: ok(), secret: "made up"}}
  end

  describe "a change of the owner" do
    @new_owner "87654321-1234-5678-1234-567812345678"

    test "needs a user who can add the repository", %{project: project} do
      repository_hub(project, %{"DescribeRemoteRepository" => remote(addable: true)})

      assert call(:change_project_owner, project, user_id: @new_owner) ==
               {:ok, %Projecthub.ChangeProjectOwnerResponse{metadata: ok()}}

      assert reload(project).creator_id == @new_owner

      assert_received {:request, "DescribeRemoteRepository", request, _headers}

      assert Repository.DescribeRemoteRepositoryRequest.decode(request) == %Repository.DescribeRemoteRepositoryRequest{
               user_id: @new_owner,
               url: "git@github.com:a/b.git",
               integration_type: :GITHUB_APP
             }
    end

    test "is refused with the reason", %{project: project} do
      repository_hub(project, %{"DescribeRemoteRepository" => remote(addable: false, reason: "No access")})

      assert call(:change_project_owner, project, user_id: @new_owner) ==
               {:ok, %Projecthub.ChangeProjectOwnerResponse{metadata: failed("No access")}}

      assert reload(project).creator_id == project.creator_id
    end
  end

  test "onboarding ends only for a project that is there", %{project: project} do
    repository_hub(project, %{})
    assert {:ok, %{metadata: metadata}} = call(:finish_onboarding, project)
    assert metadata == ok()

    id = Ecto.UUID.generate()

    assert call(:finish_onboarding, %{project | id: id}) ==
             {:ok, %Projecthub.FinishOnboardingResponse{metadata: not_found(id)}}
  end

  describe "a project that isn't there" do
    test "is told with its id", %{project: project} do
      id = Ecto.UUID.generate()

      for {name, _request} <- @calls, name != :regenerate_webhook_secret do
        assert {:ok, %{metadata: metadata}} = call(name, %{project | id: id})
        assert {name, metadata} == {name, not_found(id)}
      end
    end

    test "is told with its name if there was no id", %{project: project} do
      meta = %{meta() | org_id: project.organization_id}

      for {name, request} <- [describe: Projecthub.DescribeRequest, destroy: Projecthub.DestroyRequest] do
        assert {:ok, %{metadata: %{status: status}}} = call(name, struct(request, metadata: meta, name: "nothing"))
        assert {name, status} == {name, %ResponseMeta.Status{code: :NOT_FOUND, message: "project nothing not found"}}
      end
    end
  end

  test "a crash is an internal server error, without the reason" do
    error = {:error, %GRPC.RPCError{status: GRPC.Status.unknown(), message: "Internal Server Error"}}

    # Neither an id nor a name
    assert call(:describe, %Projecthub.DescribeRequest{metadata: meta()}) == error
    assert call(:restore, %Projecthub.RestoreRequest{metadata: meta()}) == error

    # No metadata
    assert call(:list, %Projecthub.ListRequest{}) == error
  end

  describe "the repository hub answers with an error" do
    test "and its text is passed on", %{project: project} do
      for {name, remote_name} <- remote_names() do
        repository_hub(project, %{remote_name => {:error, @failed, "Token expired: é%"}})

        assert {:ok, %{metadata: metadata}} = call(name, project)
        assert {name, metadata} == {name, failed("Token expired: é%")}
      end
    end

    test "and one without a text doesn't say which", %{project: project} do
      for {name, remote_name} <- remote_names() do
        repository_hub(project, %{remote_name => {:error, @failed, ""}})

        assert {:ok, %{metadata: %{status: status}}} = call(name, project)
        assert {name, status} == {name, %ResponseMeta.Status{code: :FAILED_PRECONDITION, message: ""}}
      end
    end

    test "and a deploy key that isn't there is told like a project that isn't there", %{project: project} do
      for {name, answer} <- [
            check_deploy_key: not_found(project.id),
            regenerate_deploy_key: not_found(project.id),
            check_webhook: failed("gone"),
            regenerate_webhook: failed("gone")
          ] do
        repository_hub(project, %{remote_names()[name] => {:error, @not_found, "gone"}})
        assert {:ok, %{metadata: metadata}} = call(name, project)
        assert {name, metadata} == {name, answer}
      end
    end

    test "and hanging up is told with a text", %{project: project} do
      for {name, remote_name} <- remote_names() do
        repository_hub(project, %{remote_name => :close})

        assert {:ok, %{metadata: %{status: %{code: :FAILED_PRECONDITION, message: text}}}} = call(name, project)
        assert {name, true} == {name, String.contains?(text, "closed")}
      end
    end
  end

  test "a project without its repository can't be described", %{project: project} do
    use_repository_hub(RawService.start(fn _name, _request -> {:error, 14, "busy"} end))

    assert {:error, %GRPC.RPCError{status: status}} = call(:describe, project)
    assert status == GRPC.Status.unknown()
  end

  describe "a project" do
    test "is described with all that it has", %{project: project} do
      {:ok, project} =
        Elixir.Projecthub.Models.Project.update_record(project, %{
          cache_id: Ecto.UUID.generate(),
          docker_registry_id: Ecto.UUID.generate(),
          permissions_setup: true,
          analysis: %{"docker" => %{"found" => true}},
          state: "error",
          state_reason: "Some reason",
          public: true,
          build_pr: true,
          build_forked_pr: true,
          allowed_secrets: "a,b",
          allowed_contributors: "ann,ben",
          allow_sem_approve_include_secrets: true,
          debug_empty: true,
          debug_default_branch: true,
          debug_non_default_branch: true,
          debug_pr: true,
          debug_forked_pr: true,
          debug_tag: true,
          attach_default_branch: true,
          attach_non_default_branch: true,
          attach_pr: true,
          attach_forked_pr: true,
          attach_tag: true
        })

      repository_hub(project, %{}, private: false, hook_id: "h", connected: true, default_branch: "main")

      permissions = [:DEFAULT_BRANCH, :NON_DEFAULT_BRANCH, :PULL_REQUEST, :FORKED_PULL_REQUEST, :TAG]

      assert {:ok, %{metadata: metadata, project: described}} = call(:describe, project)
      assert metadata == ok()

      # Not a part of the answer, although a project has it
      assert described.spec.repository.run_present == nil

      assert described.metadata == %Projecthub.Project.Metadata{
               id: project.id,
               name: project.name,
               owner_id: project.creator_id,
               org_id: project.organization_id,
               description: project.description,
               created_at: %Google.Protobuf.Timestamp{seconds: DateTime.to_unix(project.created_at)}
             }

      assert described.status == %Status{
               state: :ERROR,
               state_reason: "Some reason",
               cache: %Status.Cache{state: :READY},
               artifact_store: %Status.ArtifactStore{state: :READY},
               repository: %Status.Repository{state: :READY},
               analysis: %Status.Analysis{state: :READY},
               permissions: %Status.Permissions{state: :READY}
             }

      assert described.spec == %Spec{
               repository: %Spec.Repository{
                 id: "repository",
                 url: "git@github.com:a/b.git",
                 name: "b",
                 owner: "a",
                 run_on: [:TAGS, :BRANCHES, :PULL_REQUESTS, :FORKED_PULL_REQUESTS, :DRAFT_PULL_REQUESTS],
                 forked_pull_requests: %Spec.Repository.ForkedPullRequests{
                   allowed_secrets: ["a", "b"],
                   allowed_contributors: ["ann", "ben"],
                   allow_sem_approve_include_secrets: true
                 },
                 pipeline_file: "a.yml",
                 status: %Spec.Repository.Status{
                   pipeline_files: [%Spec.Repository.Status.PipelineFile{path: "a.yml", level: :PIPELINE}]
                 },
                 whitelist: %Spec.Repository.Whitelist{branches: ["master"], tags: ["v1"]},
                 public: true,
                 integration_type: :GITHUB_APP,
                 connected: true,
                 default_branch: "main"
               },
               public: true,
               visibility: :PUBLIC,
               custom_permissions: true,
               debug_permissions: [:EMPTY | permissions],
               attach_permissions: permissions,
               cache_id: project.cache_id,
               artifact_store_id: project.artifact_store_id,
               docker_registry_id: project.docker_registry_id
             }
    end

    test "is described with the little that it has", %{project: project} do
      {:ok, project} =
        Elixir.Projecthub.Models.Project.update_record(project, %{
          artifact_store_id: nil,
          custom_permissions: false,
          build_tag: false,
          build_branch: false,
          build_draft_pr: false,
          state: "initializing"
        })

      use_repository_hub(
        RawService.start(fn "DescribeMany", _request ->
          repository = %Repository.Repository{id: "repository", project_id: project.id, private: true}
          {:ok, Repository.DescribeManyResponse.encode(%Repository.DescribeManyResponse{repositories: [repository]})}
        end)
      )

      assert {:ok, %{project: described}} = call(:describe, project)

      assert described.status == %Status{
               state: :INITIALIZING,
               cache: %Status.Cache{},
               artifact_store: %Status.ArtifactStore{},
               repository: %Status.Repository{},
               analysis: %Status.Analysis{},
               permissions: %Status.Permissions{}
             }

      assert described.spec == %Spec{
               repository: %Spec.Repository{
                 id: "repository",
                 forked_pull_requests: %Spec.Repository.ForkedPullRequests{}
               },
               private: true,
               visibility: :PRIVATE
             }
    end
  end

  test "a new project without settings for its repository gets empty ones", %{project: project} do
    use_repository_hub(
      RawService.start(fn
        "DescribeRemoteRepository", _request ->
          remote(addable: true, name: "b", owner: "a", url: "git@github.com:a/b.git")

        "Create", request ->
          id = Repository.CreateRequest.decode(request).project_id
          repository = %Repository.Repository{id: "repository", project_id: id}
          {:ok, Repository.CreateResponse.encode(%Repository.CreateResponse{repository: repository})}

        "DescribeMany", request ->
          [id] = Repository.DescribeManyRequest.decode(request).project_ids
          repository = %Repository.Repository{id: "repository", project_id: id}
          {:ok, Repository.DescribeManyResponse.encode(%Repository.DescribeManyResponse{repositories: [repository]})}
      end)
    )

    spec = %Spec{repository: %Spec.Repository{url: "git@github.com:a/b.git", integration_type: :GITHUB_APP}}

    request = %Projecthub.CreateRequest{
      metadata: %{
        meta()
        | org_id: project.organization_id,
          user_id: project.creator_id,
          req_id: Ecto.UUID.generate()
      },
      project: %Projecthub.Project{metadata: %Projecthub.Project.Metadata{name: "new"}, spec: spec}
    }

    assert {:ok, %Projecthub.CreateResponse{metadata: %{status: %{code: :OK}}, project: created}} =
             call(:create, request)

    assert_received {:request, "Create", request, _headers}
    request = Repository.CreateRequest.decode(request)
    assert request.commit_status == %Spec.Repository.Status{pipeline_files: []}
    assert request.whitelist == %Spec.Repository.Whitelist{branches: [], tags: []}

    assert request.project_id == created.metadata.id
    assert request.pipeline_file == ".semaphore/semaphore.yml"
    assert request.repository_url == "git@github.com:a/b.git"
    assert request.integration_type == :GITHUB_APP
  end

  defp remote_names do
    [
      check_deploy_key: "CheckDeployKey",
      regenerate_deploy_key: "RegenerateDeployKey",
      check_webhook: "CheckWebhook",
      regenerate_webhook: "RegenerateWebhook",
      change_project_owner: "DescribeRemoteRepository",
      github_app_switch: "Update"
    ]
  end

  defp remote(values) do
    repository = struct(Repository.RemoteRepository, values)

    {:ok,
     Repository.DescribeRemoteRepositoryResponse.encode(%Repository.DescribeRemoteRepositoryResponse{
       remote_repository: repository
     })}
  end

  defp use_repository_hub(address), do: RawService.use_address(:repositoryhub_grpc_endpoint, address)

  defp repository_hub(project, answers, values \\ []) do
    repository =
      struct(
        %Repository.Repository{
          id: "repository",
          project_id: project.id,
          name: "b",
          owner: "a",
          url: "git@github.com:a/b.git",
          pipeline_file: "a.yml",
          integration_type: :GITHUB_APP,
          commit_status: %Spec.Repository.Status{
            pipeline_files: [%Spec.Repository.Status.PipelineFile{path: "a.yml", level: :PIPELINE}]
          },
          whitelist: %Spec.Repository.Whitelist{branches: ["master"], tags: ["v1"]}
        },
        values
      )

    all = Repository.DescribeManyResponse.encode(%Repository.DescribeManyResponse{repositories: [repository]})

    use_repository_hub(
      RawService.start(fn
        "DescribeMany", _request -> {:ok, all}
        name, _request -> Map.fetch!(answers, name)
      end)
    )
  end

  defp call(name, project_or_request, values \\ [])

  defp call(name, %Elixir.Projecthub.Models.Project{id: id}, values) do
    request = Keyword.get(@calls, name, Projecthub.DescribeRequest)
    call(name, struct(request, [id: id, metadata: meta()] ++ values), [])
  end

  defp call(name, request, _values) do
    {:ok, channel} = Support.Grpc.connect()
    apply(Stub, name, [channel, request])
  end

  defp meta, do: %Projecthub.RequestMeta{api_version: "v1", kind: "Project", req_id: "r", user_id: "u"}

  defp answer(status), do: %ResponseMeta{api_version: "v1", kind: "Project", req_id: "r", user_id: "u", status: status}
  defp ok, do: answer(%ResponseMeta.Status{code: :OK})
  defp not_found(id), do: answer(%ResponseMeta.Status{code: :NOT_FOUND, message: "project #{id} not found"})
  defp failed(message), do: answer(%ResponseMeta.Status{code: :FAILED_PRECONDITION, message: message})

  defp reload(project), do: Repo.get(Elixir.Projecthub.Models.Project, project.id)
end
