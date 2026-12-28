defmodule Ppl.AnswersOfServicesTest do
  @moduledoc """
  What the clients make of encoded answers, for every value of the enums that they read.
  """

  use ExUnit.Case, async: false

  alias InternalApi.{Feature, Organization, PreFlightChecksHub, Projecthub, RepoProxy, User}
  alias Plumber.Proto
  alias Ppl.PplSubInits.STMHandler.Compilation.ProjectClient
  alias Test.Support.GrpcServerHelper

  defmodule Hooks do
    use GRPC.Server, service: InternalApi.RepoProxy.RepoProxyService.Service, codecs: [Plumber.Grpc.Messages]

    def describe(_request, _stream), do: Application.get_env(:ppl, :test_answer)

    def create_blank(request, _stream) do
      send(:answers_test, {:request, request.__struct__.encode(request)})
      Application.get_env(:ppl, :test_answer)
    end
  end

  defmodule Users do
    use GRPC.Server, service: InternalApi.User.UserService.Service, codecs: [Plumber.Grpc.Messages]
    def describe(_request, _stream), do: Application.get_env(:ppl, :test_answer)
  end

  defmodule Organizations do
    use GRPC.Server, service: InternalApi.Organization.OrganizationService.Service, codecs: [Plumber.Grpc.Messages]
    def fetch_organization_settings(_, _stream), do: Application.get_env(:ppl, :test_answer)
  end

  defmodule Checks do
    use GRPC.Server, service: InternalApi.PreFlightChecksHub.PreFlightChecksService.Service, codecs: [Plumber.Grpc.Messages]

    def describe(request, _stream) do
      send(:answers_test, {:request, request.__struct__.encode(request)})
      Application.get_env(:ppl, :test_answer)
    end
  end

  defmodule Features do
    use GRPC.Server, service: InternalApi.Feature.FeatureService.Service, codecs: [Plumber.Grpc.Messages]
    def list_organization_features(_, _stream), do: Application.get_env(:ppl, :test_answer)
  end

  defmodule Projects do
    use GRPC.Server, service: InternalApi.Projecthub.ProjectService.Service, codecs: [Plumber.Grpc.Messages]
    def describe(_request, _stream), do: Application.get_env(:ppl, :test_answer)
  end

  setup do
    Process.register(self(), :answers_test)
    :ok
  end

  describe "hooks" do
    setup do: start(Hooks, ["INTERNAL_API_URL_REPO_PROXY", "REPO_PROXY_NEW_GRPC_URL"])

    test "each type of reference" do
      for {type, expected} <- [BRANCH: "branch", TAG: "tag", PR: "pr"] do
        hook = %{hook_id: "hook", git_ref_type: type, pr_mergeable: true, branch_name: "ž"}
        answer(RepoProxy.DescribeResponse, status: %{code: :OK}, hook: hook)

        assert {:ok, map} = Ppl.RepoProxyClient.describe("hook")
        assert %{git_ref_type: ^expected, pr_mergeable: true, branch_name: "ž", tag_name: ""} = map
        assert map |> Map.keys() |> length() == 23
      end
    end

    test "each status" do
      answer(RepoProxy.DescribeResponse, status: %{code: :OK})
      assert {:ok, nil} = Ppl.RepoProxyClient.describe("hook")

      answer(RepoProxy.DescribeResponse, status: %{code: :BAD_PARAM, message: "text"})
      assert {:error, "text"} = Ppl.RepoProxyClient.describe("hook")
    end

    test "each way to start a pipeline" do
      repo = %{owner: "o", repo_name: "r", branch_name: "b", commit_sha: "c", repository_id: "i"}
      answer(RepoProxy.CreateBlankResponse, hook_id: "h", branch_id: "br", repo: repo)

      for {triggered_by, name} <- [
            {"hook", :HOOK},
            {"schedule", :SCHEDULE},
            {"api", :API},
            {"manual_run", :MANUAL_RUN}
          ] do
        request = %{
          id: "pipeline",
          wf_id: "workflow",
          request_token: "token",
          request_args: %{
            "triggered_by" => triggered_by,
            "requester_id" => "user",
            "project_id" => "project",
            "file_name" => "semaphore.yml",
            "branch_name" => "master",
            "commit_sha" => "1234",
            "service" => "git_hub"
          }
        }

        assert {:ok, %{hook_id: "h", branch_id: "br", wf_id: "", repo: ^repo}} =
                 Ppl.RepoProxyClient.create_blank(request)

        assert_requested(RepoProxy.CreateBlankRequest, %{
          pipeline_id: "pipeline",
          wf_id: "workflow",
          request_token: "token",
          requester_id: "user",
          project_id: "project",
          definition_file: "semaphore.yml",
          triggered_by: name,
          git: %{reference: "refs/heads/master", commit_sha: "1234"}
        })
      end
    end
  end

  test "users: each status, and names for the enums" do
    start(Users, ["INTERNAL_API_URL_USER"])

    for type <- [:GITHUB, :BITBUCKET, :GITLAB], scope <- [:NONE, :EMAIL, :PUBLIC, :PRIVATE] do
      provider = %{type: type, scope: scope, login: "l", uid: "u"}
      answer(User.DescribeResponse, status: %{code: :OK}, repository_providers: [provider])

      assert {:ok, user} = Ppl.UserClient.describe("user")
      assert %{repository_providers: [^provider], github_scope: :NONE, user: nil} = user
    end

    for scope <- [:NONE, :PUBLIC, :PRIVATE] do
      answer(User.DescribeResponse, status: %{code: :OK}, github_scope: scope)
      assert {:ok, %{github_scope: ^scope, status: %{code: :OK}}} = Ppl.UserClient.describe("user")
    end

    answer(User.DescribeResponse, status: %{code: :BAD_PARAM, message: "text"})
    assert {:error, "text"} = Ppl.UserClient.describe("user")
  end

  test "organizations: settings" do
    start(Organizations, ["INTERNAL_API_URL_ORGANIZATION"])

    settings = [%{key: "a", value: "1"}, %{key: "b"}]
    answer(Organization.FetchOrganizationSettingsResponse, settings: settings)
    assert {:ok, %{"a" => "1", "b" => ""}} = Ppl.OrgClient.fetch_settings("organization")
  end

  test "pre-flight checks: each status that is read, and all fields" do
    start(Checks, ["INTERNAL_API_URL_PFC"])

    answer(PreFlightChecksHub.DescribeResponse,
      status: %{code: :OK},
      pre_flight_checks: %{
        organization_pfc: %{commands: ["a"], secrets: ["s"], requester_id: "user"},
        project_pfc: %{commands: ["b"], agent: %{machine_type: "m", os_image: "i"}}
      }
    )

    assert {:ok,
            %{
              "organization_pfc" => %{"commands" => ["a"], "secrets" => ["s"]},
              "project_pfc" => %{
                "commands" => ["b"],
                "secrets" => [],
                "agent" => %{"machine_type" => "m", "os_image" => "i"}
              }
            }} == Ppl.PFCClient.describe("organization", "project")

    assert_requested(PreFlightChecksHub.DescribeRequest, %{
      level: :EVERYTHING,
      organization_id: "organization",
      project_id: "project"
    })

    answer(PreFlightChecksHub.DescribeResponse, status: %{code: :NOT_FOUND})
    assert {:ok, :undefined} = Ppl.PFCClient.describe("organization", "project")

    answer(PreFlightChecksHub.DescribeResponse, status: %{code: :INTERNAL})
    assert {:error, %CaseClauseError{}} = Ppl.PFCClient.describe("organization", "project")
  end

  test "features: each state" do
    start(Features, ["INTERNAL_API_URL_FEATURE"])

    for {state, expected} <- [HIDDEN: [], ZERO_STATE: [:zero_state], ENABLED: [:enabled]] do
      feature = %{type: "f", name: "Name", description: "Text"}

      answer(Feature.ListOrganizationFeaturesResponse,
        organization_features: [
          %{feature: feature, availability: %{state: state, quantity: 4_294_967_295}}
        ]
      )

      assert {:ok, features} = Ppl.FeatureHubProvider.provide_features("organization")
      assert {state, expected} == {state, Enum.map(features, & &1.state)}

      for feature <- features do
        assert %{type: "f", name: "Name", description: "Text", quantity: 4_294_967_295} = feature
      end
    end
  end

  test "projects: each status, and names for the enums" do
    start(Projects, ["INTERNAL_API_URL_PROJECT"])

    answer(Projecthub.DescribeResponse,
      metadata: %{status: %{code: :OK}},
      project: %{
        metadata: %{id: "id", created_at: %{seconds: 1_700_000_000, nanos: 123_456_789}},
        spec: %{
          artifact_store_id: "store",
          visibility: :PRIVATE,
          repository: %{url: "u", integration_type: :GITLAB}
        }
      }
    )

    assert {:ok, project} = ProjectClient.describe("project")
    assert project.metadata.created_at == ~U[2023-11-14 22:13:20.123456Z]
    assert %{artifact_store_id: "store", visibility: :PRIVATE} = project.spec
    assert %{url: "u", integration_type: :GITLAB} = project.spec.repository

    status = %{code: :NOT_FOUND, message: "text"}
    answer(Projecthub.DescribeResponse, metadata: %{status: status})
    assert {:error, "text"} = ProjectClient.describe("project")

    status = %{code: :FAILED_PRECONDITION, message: "text"}
    answer(Projecthub.DescribeResponse, metadata: %{status: status})

    assert {:error, %{metadata: %{status: ^status}, project: nil}} =
             ProjectClient.describe("project")
  end

  defp start(server, variables) do
    {:ok, %{port: port}} = GrpcServerHelper.start_server_with_cleanup(server)
    before = Map.new(variables, &{&1, System.get_env(&1)})
    for variable <- variables, do: GrpcServerHelper.setup_service_url(variable, port)

    on_exit(fn ->
      for {name, value} <- before,
          do: if(value, do: System.put_env(name, value), else: System.delete_env(name))
    end)

    :ok
  end

  defp answer(module, fields),
    do: Application.put_env(:ppl, :test_answer, Proto.deep_new!(module, fields))

  defp assert_requested(module, fields) do
    expected = module |> Proto.deep_new!(fields) |> module.encode()
    assert_receive {:request, ^expected}
  end
end
