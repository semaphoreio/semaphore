defmodule HooksProcessor.Clients.ClientConnectionsTest do
  @moduledoc """
  Every call to another service opens a connection of its own. None of them may stay behind once
  the call is over, or once the process that made it is gone.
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

  @grpc_port 20_060
  @calls 20

  @webhook %{
    id: "hook",
    project_id: "project",
    repository_id: "repository",
    organization_id: "organization",
    received_at: ~U[2023-11-14 22:13:20.123456Z]
  }

  @data %{
    branch_name: "main",
    display_name: "main",
    pr_name: "",
    pr_number: 0,
    requester_id: "",
    branch_id: "branch",
    provider: "git",
    yml_file: ".semaphore/semaphore.yml",
    owner: "owner",
    repo_name: "repo",
    commit_sha: "sha"
  }

  @keys [
    :branch_api_grpc_url,
    :plumber_grpc_url,
    :projecthub_grpc_url,
    :rbac_api_grpc_url,
    :repository_grpc_url,
    :user_api_grpc_url
  ]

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

    urls = for key <- @keys, do: {key, Application.get_env(:hooks_processor, key)}

    GRPC.Server.start(mocks, @grpc_port)

    on_exit(fn ->
      GRPC.Server.stop(mocks)
      Test.Helpers.wait_until_stopped(mocks)
      for {key, url} <- urls, do: Application.put_env(:hooks_processor, key, url)
    end)
  end

  setup do
    connect_to("localhost:#{@grpc_port}")

    GrpcMock.stub(RepositoryServiceMock, :verify_webhook_signature, fn request, _stream ->
      if request.repository_id == "slow", do: Process.sleep(6_500)
      %InternalApi.Repository.VerifyWebhookSignatureResponse{valid: true}
    end)

    GrpcMock.stub(UserServiceMock, :describe_by_email, fn _request, _stream ->
      %InternalApi.User.User{id: "user"}
    end)

    GrpcMock.stub(AdminServiceMock, :terminate_all, fn _request, _stream ->
      %InternalApi.Plumber.TerminateAllResponse{response_status: %InternalApi.Plumber.ResponseStatus{code: :OK}}
    end)

    assert {:ok, true} = verify("repository")
    Process.sleep(500)

    :ok
  end

  test "after successful calls" do
    assert_nothing_left(fn ->
      for _ <- 1..@calls do
        assert {:ok, true} = verify("repository")
        assert {:ok, %{id: "user"}} = UserClient.describe_by_email("a@example.com")

        # This client works in the process of the caller
        assert :ok =
                 fn -> AdminClient.terminate_all_pipelines("project", "main", :BRANCH_DELETION) end
                 |> Task.async()
                 |> Task.await()
      end
    end)
  end

  test "after calls that time out" do
    assert_nothing_left(fn ->
      in_parallel(fn -> assert {:error, _} = verify("slow") end)
      # The fake service is still answering the last calls
      Process.sleep(1_500)
    end)
  end

  # A worker that takes too long is stopped, at any point of its work
  test "after callers that are killed in the middle of a call" do
    assert_nothing_left(fn ->
      for delay <- 1..(@calls * 6) do
        {caller, monitor} =
          spawn_monitor(fn ->
            RepositoryClient.verify_webhook_signature_grpc(%InternalApi.Repository.VerifyWebhookSignatureRequest{})
          end)

        wait_microseconds(delay * 25)
        Process.exit(caller, :kill)
        assert_receive {:DOWN, ^monitor, :process, ^caller, _reason}
      end
    end)
  end

  test "after calls to a service that is down" do
    connect_to("localhost:1")

    assert_nothing_left(fn ->
      in_parallel(fn -> assert {:error, _} = verify("repository") end)
    end)
  end

  test "every client gives up on a service that is down within 6 seconds" do
    connect_to("localhost:1")

    assert_errors(6_000)
  end

  test "every client gives up on a service that accepts connections and never answers" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    connect_to("localhost:#{port}")

    assert_errors(16_500)

    :gen_tcp.close(listener)
  end

  test "a service without an address is an error, not a crash" do
    connect_to(nil)

    for {_name, call} <- clients(), do: assert({:error, _} = call.())
  end

  defp assert_errors(time_limit) do
    clients()
    |> Enum.map(fn {name, call} -> Task.async(fn -> {name, :timer.tc(call)} end) end)
    |> Task.await_many(30_000)
    |> Enum.each(fn {name, {time, result}} ->
      assert {name, {:error, _}} = {name, result}
      assert {name, true} == {name, div(time, 1_000) < time_limit}
    end)
  end

  defp clients do
    [
      branch: fn -> BranchClient.find_or_create(@webhook, @data) end,
      branch_describe: fn -> BranchClient.describe(@webhook, @data) end,
      branch_archive: fn -> BranchClient.archive("branch", @webhook) end,
      projecthub: fn -> ProjectHubClient.describe_project("project") end,
      rbac: fn -> RBACClient.member?("organization", "user") end,
      repository: fn -> verify("repository") end,
      revision: fn -> RepositoryClient.describe_revision("repository", "refs/heads/main", "") end,
      user: fn -> UserClient.describe("user") end,
      user_by_provider: fn -> UserClient.describe_by_repository_provider("uid", "gitlab") end,
      user_by_email: fn -> UserClient.describe_by_email("a@example.com") end,
      workflow: fn -> WorkflowClient.schedule_workflow(@webhook, @data) end
    ]
  end

  defp verify(repository_id),
    do: RepositoryClient.verify_webhook_signature("organization", repository_id, "{}", "signature")

  defp connect_to(url), do: Enum.each(@keys, &Application.put_env(:hooks_processor, &1, url))

  defp wait_microseconds(time) do
    stop = System.monotonic_time(:microsecond) + time

    fn -> System.monotonic_time(:microsecond) end
    |> Stream.repeatedly()
    |> Enum.find(&(&1 >= stop))
  end

  defp in_parallel(fun) do
    1..@calls |> Enum.map(fn _ -> Task.async(fun) end) |> Task.await_many(30_000)
  end

  # A leak leaves at least one process, socket or stored term for each call
  defp assert_nothing_left(fun) do
    before = usage()
    fun.()

    assert Enum.any?(1..100, fn _ ->
             Process.sleep(100)
             Enum.all?(usage(), fn {key, count} -> count < before[key] + div(@calls, 5) end)
           end),
           "before: #{inspect(before)}, after: #{inspect(usage())}"
  end

  defp usage do
    %{
      processes: length(Process.list()),
      ports: length(Port.list()),
      terms: :persistent_term.info().count
    }
  end
end
