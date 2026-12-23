defmodule HooksProcessor.Hooks.Api.ErrorsTest do
  @moduledoc """
  The status and the text that callers of the API get when something goes wrong.
  """

  use ExUnit.Case

  alias InternalApi.{Branch, PlumberWF, Projecthub, Repository, User}
  alias InternalApi.RepoProxy.{CreateRequest, DescribeRequest, RepoProxyService}

  @grpc_port 20_062
  @reports_port 20_063
  @keys [
    :branch_api_grpc_url,
    :plumber_grpc_url,
    :projecthub_grpc_url,
    :repository_grpc_url,
    :user_api_grpc_url
  ]

  @invalid_argument 3
  @not_found 5
  @unimplemented 12
  @unavailable 14

  defmodule Reports do
    @moduledoc false
    import Plug.Conn

    def init(test), do: test

    def call(conn, test) do
      {:ok, body, conn} = read_body(conn)

      for line <- String.split(body, "\n"), {:ok, report = %{"event_id" => _, "level" => _}} <- [Jason.decode(line)] do
        send(test, {:report, List.first(report["exception"] || [%{}])["type"], report["message"]})
      end

      send_resp(conn, 200, ~s({"id": "1"}))
    end
  end

  setup_all do
    mocks = [BranchServiceMock, ProjectHubServiceMock, RepositoryServiceMock, UserServiceMock, WorkflowServiceMock]
    urls = for key <- @keys, do: {key, Application.get_env(:hooks_processor, key)}

    GRPC.Server.start(mocks, @grpc_port)

    on_exit(fn ->
      GRPC.Server.stop(mocks)
      Test.Helpers.wait_until_stopped(mocks)
      for {key, url} <- urls, do: Application.put_env(:hooks_processor, key, url)
    end)
  end

  setup do
    Test.Helpers.truncate_db()
    for key <- @keys, do: Application.put_env(:hooks_processor, key, "localhost:#{@grpc_port}")

    GrpcMock.stub(ProjectHubServiceMock, :describe, fn request, _ ->
      %Projecthub.DescribeResponse{
        project: %Projecthub.Project{
          metadata: %Projecthub.Project.Metadata{id: request.id, org_id: UUID.uuid4()},
          spec: %Projecthub.Project.Spec{
            repository: %Projecthub.Project.Spec.Repository{
              id: UUID.uuid4(),
              owner: "owner",
              name: "name",
              pipeline_file: ".semaphore/semaphore.yml"
            }
          }
        },
        metadata: %Projecthub.ResponseMeta{status: %Projecthub.ResponseMeta.Status{code: :OK}}
      }
    end)

    GrpcMock.stub(RepositoryServiceMock, :describe_revision, fn _request, _ ->
      %Repository.DescribeRevisionResponse{commit: %Repository.Commit{sha: "sha"}}
    end)

    GrpcMock.stub(UserServiceMock, :describe, fn request, _ ->
      %User.DescribeResponse{user: %User.User{id: request.user_id}}
    end)

    GrpcMock.stub(BranchServiceMock, :find_or_create, fn _request, _ ->
      %Branch.FindOrCreateResponse{
        branch: %Branch.Branch{id: UUID.uuid4()},
        status: %InternalApi.ResponseStatus{code: :OK}
      }
    end)

    :ok
  end

  test "another service doesn't find something" do
    GrpcMock.stub(ProjectHubServiceMock, :describe, fn _request, _ ->
      %Projecthub.DescribeResponse{
        metadata: %Projecthub.ResponseMeta{
          status: %Projecthub.ResponseMeta.Status{code: :NOT_FOUND, message: "Project été not found\n"}
        }
      }
    end)

    assert create() == {@invalid_argument, ~S({:error, "Project été not found\n"})}
  end

  test "another service refuses the call" do
    GrpcMock.stub(ProjectHubServiceMock, :describe, fn _request, _ ->
      raise GRPC.RPCError, status: @not_found, message: "Not here"
    end)

    assert create() == {@invalid_argument, ~S({:error, %GRPC.RPCError{status: 5, message: "Not here"}})}
  end

  test "another service answers that it is unavailable" do
    GrpcMock.stub(ProjectHubServiceMock, :describe, fn _request, _ ->
      raise GRPC.RPCError, status: @unavailable, message: "Try later"
    end)

    assert create() == {@unavailable, "Try later"}
  end

  test "another service can't be reached" do
    Application.put_env(:hooks_processor, :projecthub_grpc_url, "localhost:1")

    assert create() ==
             {@invalid_argument, ~S({:error, {:shutdown, {%MatchError{term: {:error, :timeout}}, []}}})}
  end

  test "the workflow is refused" do
    GrpcMock.stub(WorkflowServiceMock, :schedule, fn _request, _ ->
      %PlumberWF.ScheduleResponse{
        status: %InternalApi.Status{code: :INVALID_ARGUMENT, message: "No pipeline file"}
      }
    end)

    assert create() ==
             {@invalid_argument,
              ~S({:error, %InternalApi.Status{code: :INVALID_ARGUMENT, message: "No pipeline file", __unknown_fields__: []}})}

    GrpcMock.stub(WorkflowServiceMock, :schedule, fn _request, _ ->
      raise GRPC.RPCError, status: @not_found, message: "Not here"
    end)

    assert create() ==
             {@invalid_argument, ~S({:error, {:grpc_error, %GRPC.RPCError{status: 5, message: "Not here"}}})}
  end

  test "the request has no revision" do
    assert {2, _text} = call(:create, %CreateRequest{project_id: UUID.uuid4(), requester_id: UUID.uuid4()})
  end

  test "the call has no implementation" do
    assert call(:describe, %DescribeRequest{hook_id: UUID.uuid4()}) == {@unimplemented, "Not yet implemented!"}
  end

  test "a failed call makes two error reports: one from the call and one from its log entry" do
    start_supervised!({Plug.Cowboy, scheme: :http, plug: {Reports, self()}, options: [port: @reports_port]})
    Sentry.put_config(:dsn, "http://public@localhost:#{@reports_port}/1")
    on_exit(fn -> Sentry.put_config(:dsn, nil) end)

    call(:describe, %DescribeRequest{hook_id: UUID.uuid4()})

    assert_receive {:report, "GRPC.Server.Adapters.ReportException", _}, 5_000
    assert_receive {:report, nil, %{"formatted" => "Not yet implemented!"}}, 5_000
    refute_receive {:report, _, _}, 1_000

    call(:create, %CreateRequest{project_id: UUID.uuid4(), requester_id: UUID.uuid4()})

    assert_receive {:report, "GRPC.Server.Adapters.ReportException", _}, 5_000
    assert_receive {:report, "" <> _, nil}, 5_000
    refute_receive {:report, _, _}, 1_000
  end

  defp create do
    call(:create, %CreateRequest{
      project_id: UUID.uuid4(),
      requester_id: UUID.uuid4(),
      git: %CreateRequest.Git{reference: "refs/heads/main"}
    })
  end

  defp call(name, request) do
    {:ok, channel} = GRPC.Stub.connect("localhost:50050")
    result = apply(RepoProxyService.Stub, name, [channel, request, [timeout: 10_000]])
    GRPC.Stub.disconnect(channel)

    assert {:error, %GRPC.RPCError{status: status, message: message}} = result
    {status, message}
  end
end
