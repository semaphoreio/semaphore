defmodule HooksProcessor.Clients.ClientRequestsTest do
  @moduledoc """
  The services that read these requests are deployed on their own schedule, so the encoding has
  to stay the same byte for byte.
  """

  use ExUnit.Case

  alias HooksProcessor.Clients.{
    AdminClient,
    BranchClient,
    ProjectHubClient,
    RBACClient,
    RepositoryClient,
    UserClient,
    WorkflowClient
  }

  alias InternalApi.{Branch, Plumber, PlumberWF, Projecthub, RBAC, Repository, User}

  @grpc_port 20_059

  @webhook %{
    id: "hook",
    project_id: "project",
    repository_id: "repository",
    organization_id: "organization",
    received_at: ~U[2023-11-14 22:13:20.123456Z]
  }

  @data %{
    branch_name: "feature/été",
    display_name: "feature/été",
    pr_name: "",
    pr_number: 0,
    requester_id: "requester",
    branch_id: "branch",
    provider: "git",
    yml_file: ".semaphore/semaphore.yml",
    owner: "owner",
    repo_name: "repo",
    commit_sha: "sha"
  }

  @workflow "1A2D0A056F776E657212047265706F220D666561747572652FC3A974C3A92A03736861320A7265706F7369746F7279" <>
              "320770726F6A6563743A066272616E63684204686F6F6B4A04686F6F6B" <>
              "5A182E73656D6170686F72652F73656D6170686F72652E796D6C" <>
              "62097265717565737465726A0C6F7267616E697A6174696F6E720D666561747572652FC3A974C3A9"

  @project_and_repository "0A0770726F6A656374120A7265706F7369746F7279"

  setup_all do
    mocks = [
      AdminServiceMock,
      BranchServiceMock,
      ProjectHubServiceMock,
      RBACServiceMock,
      RepositoryServiceMock,
      UserServiceMock,
      WorkflowServiceMock
    ]

    keys = [
      :branch_api_grpc_url,
      :plumber_grpc_url,
      :projecthub_grpc_url,
      :rbac_api_grpc_url,
      :repository_grpc_url,
      :user_api_grpc_url
    ]

    urls = for key <- keys, do: {key, Application.get_env(:hooks_processor, key)}
    for key <- keys, do: Application.put_env(:hooks_processor, key, "localhost:#{@grpc_port}")

    GRPC.Server.start(mocks, @grpc_port)

    on_exit(fn ->
      GRPC.Server.stop(mocks)
      Test.Helpers.wait_until_stopped(mocks)
      for {key, url} <- urls, do: Application.put_env(:hooks_processor, key, url)
    end)
  end

  test "schedule a workflow" do
    answer = %PlumberWF.ScheduleResponse{
      wf_id: "workflow",
      ppl_id: "pipeline",
      status: %InternalApi.Status{code: :OK}
    }

    for {provider, service} <- [{"github", ""}, {"bitbucket", "1003"}, {"gitlab", "1004"}, {"git", "1005"}] do
      call = fn -> WorkflowClient.schedule_workflow(@webhook, %{@data | provider: provider}) end

      assert {request, {:ok, %{wf_id: "workflow", ppl_id: "pipeline"}}} =
               request(WorkflowServiceMock, :schedule, answer, call)

      assert request == service <> @workflow
    end

    call = fn -> WorkflowClient.schedule_workflow(@webhook, @data, :API) end
    assert {request, {:ok, _}} = request(WorkflowServiceMock, :schedule, answer, call)
    assert request == "1005" <> @workflow <> "7802"
  end

  test "the label of a workflow has no prefix" do
    answer = %PlumberWF.ScheduleResponse{status: %InternalApi.Status{code: :OK}}

    for {name, label} <- [{"refs/tags/v1", "v1"}, {"pull-request-7", "7"}, {"main", "main"}] do
      call = fn -> WorkflowClient.schedule_workflow(@webhook, %{@data | branch_name: name}) end
      assert {request, {:ok, _}} = request(WorkflowServiceMock, :schedule, answer, call)
      assert String.ends_with?(request, Base.encode16(<<0x72, byte_size(label)>> <> label))
    end
  end

  test "find or create a branch" do
    answer = %Branch.FindOrCreateResponse{
      status: %InternalApi.ResponseStatus{code: :OK},
      branch: %Branch.Branch{id: "branch", name: "name"}
    }

    tag = %{@data | branch_name: "refs/tags/v1", display_name: "v1"}

    pull_request = %{
      @data
      | branch_name: "pull-request-7",
        display_name: "Title",
        pr_name: "Title",
        pr_number: 7
    }

    for {data, bytes} <- [
          {@data, "1A0D666561747572652FC3A974C3A9220D666561747572652FC3A974C3A9"},
          {tag, "1A0C726566732F746167732F7631220276312801"},
          {pull_request, "1A0E70756C6C2D726571756573742D3722055469746C65280232055469746C653807"}
        ] do
      call = fn -> BranchClient.find_or_create(@webhook, data) end

      assert {request, {:ok, %{id: "branch", name: "name"}}} =
               request(BranchServiceMock, :find_or_create, answer, call)

      assert request == @project_and_repository <> bytes
    end
  end

  test "describe and archive a branch" do
    status = %InternalApi.ResponseStatus{code: :OK}
    answer = %Branch.DescribeResponse{status: status, branch_id: "branch", branch_name: "name"}
    call = fn -> BranchClient.describe(@webhook, @data) end

    assert {"120D666561747572652FC3A974C3A91A0770726F6A656374", _} =
             request(BranchServiceMock, :describe, answer, call)

    answer = %Branch.ArchiveResponse{status: status}
    call = fn -> BranchClient.archive("branch", @webhook) end

    assert {"0A066272616E6368120B0880E2CFAA06108094EF3A", {:ok, _}} =
             request(BranchServiceMock, :archive, answer, call)
  end

  test "describe a project" do
    answer = %Projecthub.DescribeResponse{
      metadata: %Projecthub.ResponseMeta{status: %Projecthub.ResponseMeta.Status{code: :OK}},
      project: %Projecthub.Project{
        metadata: %Projecthub.Project.Metadata{id: "project", org_id: "organization"},
        spec: %Projecthub.Project.Spec{
          repository: %Projecthub.Project.Spec.Repository{
            run_on: [:BRANCHES, :TAGS],
            whitelist: %Projecthub.Project.Spec.Repository.Whitelist{branches: ["main"]}
          }
        }
      }
    }

    call = fn -> ProjectHubClient.describe_project("project") end

    assert {"0A00120770726F6A656374", {:ok, project}} =
             request(ProjectHubServiceMock, :describe, answer, call)

    assert %{id: "project", org_id: "organization", repository: repository} = project
    assert repository.run_on == [:BRANCHES, :TAGS]
    assert repository.whitelist.branches == ["main"]
    assert repository.whitelist.tags == []
  end

  test "describe a revision and verify a signature" do
    answer = %Repository.DescribeRevisionResponse{commit: %Repository.Commit{sha: "sha", msg: "été"}}
    call = fn -> RepositoryClient.describe_revision("repository", "refs/heads/main", "sha") end

    assert {"0A0A7265706F7369746F727912160A03736861120F726566732F68656164732F6D61696E",
            {:ok, %{sha: "sha", msg: "été"}}} =
             request(RepositoryServiceMock, :describe_revision, answer, call)

    for valid <- [true, false] do
      answer = %Repository.VerifyWebhookSignatureResponse{valid: valid}

      call = fn ->
        RepositoryClient.verify_webhook_signature("organization", "repository", "{}", "sha256=00")
      end

      assert {"0A0C6F7267616E697A6174696F6E120A7265706F7369746F72791A027B7D22097368613235363D3030", {:ok, ^valid}} =
               request(RepositoryServiceMock, :verify_webhook_signature, answer, call)
    end
  end

  test "describe a user" do
    user = %User.User{id: "user", name: "name"}
    answer = %User.DescribeResponse{user: user}
    call = fn -> UserClient.describe("user") end

    assert {"120475736572", {:ok, %{id: "user", name: "name"}}} =
             request(UserServiceMock, :describe, answer, call)

    for {provider, bytes} <- [
          {"github", "0A052203756964"},
          {"bitbucket", "0A0708012203756964"},
          {"gitlab", "0A0708022203756964"}
        ] do
      call = fn -> UserClient.describe_by_repository_provider("uid", provider) end

      assert {^bytes, {:ok, %{id: "user"}}} =
               request(UserServiceMock, :describe_by_repository_provider, user, call)
    end

    call = fn -> UserClient.describe_by_email("a@example.com") end

    assert {"0A0D61406578616D706C652E636F6D", {:ok, %{id: "user"}}} =
             request(UserServiceMock, :describe_by_email, user, call)
  end

  test "check a membership" do
    call = fn -> RBACClient.member?("organization", "user") end

    for {permissions, member?} <- [{["project.view"], true}, {[], false}] do
      answer = %RBAC.ListUserPermissionsResponse{permissions: permissions}

      assert {"0A0475736572120C6F7267616E697A6174696F6E", {:ok, ^member?}} =
               request(RBACServiceMock, :list_user_permissions, answer, call)
    end
  end

  test "terminate the pipelines of a deleted branch" do
    for {code, result} <- [{:OK, :ok}, {:BAD_PARAM, {:error, "message"}}] do
      status = %Plumber.ResponseStatus{code: code, message: "message"}
      answer = %Plumber.TerminateAllResponse{response_status: status}
      call = fn -> AdminClient.terminate_all_pipelines("project", "main", :BRANCH_DELETION) end

      assert {"120770726F6A6563741A046D61696E2001", ^result} =
               request(AdminServiceMock, :terminate_all, answer, call)
    end
  end

  # The bytes that the service received, and what the client made of the answer
  defp request(mock, call, answer, fun) do
    test = self()

    GrpcMock.stub(mock, call, fn request, _stream ->
      send(test, {:request, request})
      answer
    end)

    result = fun.()
    assert_received {:request, request}
    {request.__struct__.encode(request) |> Base.encode16(), result}
  end
end
