defmodule Gofer.Grpc.ConnectionsTest do
  @moduledoc """
  Calls may not leave connections or processes behind, whether they are answered or not. The
  server also has to read large messages and answer in the same words when a request fails.
  """
  use ExUnit.Case

  alias Gofer.{PlumberClient, RepoHubClient, SecrethubClient}
  alias Gofer.RBAC.{Client, Subject}
  alias Grpc.Health.V1.{Health, HealthCheckRequest, HealthCheckResponse}
  alias InternalApi.Gofer.DeploymentTargets.DeploymentTargets.Stub, as: Targets
  alias InternalApi.Gofer.DeploymentTargets.DescribeRequest
  alias InternalApi.Gofer.{PipelineDoneRequest, Switch}
  alias InternalApi.RBAC.SubjectsHaveRolesResponse
  alias InternalApi.Repository.{ListResponse, Repository}

  @subject %Subject{organization_id: "o", project_id: "p", triggerer: "u"}

  setup do
    {:ok, channel} = GRPC.Stub.connect("localhost:50055")
    {:ok, channel: channel}
  end

  test "health checks leave nothing behind", ctx do
    check = fn ->
      assert {:ok, %HealthCheckResponse{status: :SERVING}} =
               Health.Stub.check(ctx.channel, %HealthCheckRequest{})
    end

    assert_nothing_left(check, 200)
  end

  describe "calls to other services" do
    setup do
      GRPC.Server.start(RBACMock, 51_051)
      GRPC.Server.start(RepoHubMock, 51_500)
      GRPC.Server.start(Test.MockPlumberService, 50_054)

      on_exit(fn ->
        for mock <- [RBACMock, RepoHubMock, Test.MockPlumberService], do: GRPC.Server.stop(mock)
      end)

      GrpcMock.stub(RBACMock, :subjects_have_roles, fn _request, _stream ->
        %SubjectsHaveRolesResponse{}
      end)

      GrpcMock.stub(RepoHubMock, :list, fn _request, _stream ->
        %ListResponse{repositories: [%Repository{id: "r"}]}
      end)

      System.put_env("REPOHUB_GRPC_URL", "localhost:51500")
      Application.put_env(:gofer, :plumber_grpc_url, "localhost:50054")
      Application.put_env(:gofer, :test_plumber_service_describe_response, "passed")
      :ok
    end

    test "that are answered leave nothing behind" do
      assert_nothing_left(fn -> assert {:ok, _} = Client.check_roles(@subject, ["r"]) end, 100)
      assert_nothing_left(fn -> assert {:ok, "r"} = RepoHubClient.get_repo_id("p") end, 100)
      assert_nothing_left(fn -> assert {:ok, _, _, _, _} = PlumberClient.describe("p") end, 100)
    end

    # A connection that the client closes first keeps its port for a minute. A few may.
    test "that are answered give their ports back" do
      before = kept_ports(50_054)
      for _ <- 1..50, do: assert({:ok, _, _, _, _} = PlumberClient.describe("p"))
      Process.sleep(200)
      assert kept_ports(50_054) - before < 25
    end
  end

  test "calls that nobody answers leave nothing behind" do
    {:ok, listener} = :gen_tcp.listen(0, active: false, backlog: 100)
    {:ok, port} = :inet.port(listener)

    configs =
      for module <- [Client, SecrethubClient], do: {module, Application.get_env(:gofer, module)}

    for {module, _config} <- configs,
        do: Application.put_env(:gofer, module, endpoint: "localhost:#{port}", timeout: 50)

    on_exit(fn ->
      for {module, config} <- configs, do: Application.put_env(:gofer, module, config)
    end)

    assert_nothing_left(
      fn ->
        assert {:error, {:timeout, 50}} = Client.check_roles(@subject, ["r"])

        assert {:error, {:timeout, 50}} =
                 SecrethubClient.delete(
                   organization_id: "o",
                   user_id: "u",
                   secret_id: "s",
                   secret_name: "n",
                   target_id: "t"
                 )
      end,
      30
    )
  end

  # Each call ends with an error of gRPC, not when its time is over and not with a crash
  @tag :capture_log
  test "calls on a connection that breaks end at once and leave nothing behind" do
    {:ok, listener} = :gen_tcp.listen(0, active: false, backlog: 512)
    {:ok, port} = :inet.port(listener)
    for _ <- 1..8, do: spawn_link(fn -> break_connections(listener) end)

    url = Application.get_env(:gofer, :plumber_grpc_url)
    on_exit(fn -> Application.put_env(:gofer, :plumber_grpc_url, url) end)
    Application.put_env(:gofer, :plumber_grpc_url, "localhost:#{port}")

    assert_nothing_left(
      fn ->
        calls = for _ <- 1..40, do: Task.async(fn -> PlumberClient.describe("p") end)

        for answer <- Task.await_many(calls, 30_000),
            do: assert({:error, {:grpc_error, %GRPC.RPCError{}}} = answer)
      end,
      20
    )
  end

  test "a request larger than 4 MB is read", ctx do
    request = %PipelineDoneRequest{
      switch_id: UUID.uuid4(),
      result_reason: String.duplicate("a", 5_000_000)
    }

    assert {:ok, response} = Switch.Stub.pipeline_done(ctx.channel, request)
    assert %{code: :NOT_FOUND} = response.response_status
  end

  test "a request that fails unexpectedly is answered without the reason", ctx do
    assert {:error, error} = Targets.describe(ctx.channel, %DescribeRequest{target_id: "x"})
    assert {error.status, error.message} == {2, "Internal Server Error"}
  end

  # Whatever the first call opens for later ones may stay
  defp assert_nothing_left(call, times) do
    call.()
    Process.sleep(200)
    before = counts()
    for _ <- 1..times, do: call.()
    assert Enum.any?(1..100, fn _ -> settled?(before) end), inspect({before, counts()})
  end

  defp settled?({ports, processes}) do
    Process.sleep(100)
    {ports_now, processes_now} = counts()
    ports_now <= ports + 3 and processes_now <= processes + 10
  end

  # Waits up to 1.5 ms before it closes a connection, which is about when the request arrives
  defp break_connections(listener) do
    {:ok, socket} = :gen_tcp.accept(listener)
    wait_until(System.monotonic_time(:microsecond) + :rand.uniform(1_500))
    :gen_tcp.close(socket)
    break_connections(listener)
  end

  defp wait_until(time),
    do: if(System.monotonic_time(:microsecond) < time, do: wait_until(time))

  # Closed connections to a port that the system still holds (state 06) on the side of the client
  defp kept_ports(server_port) do
    remote = ":" <> (server_port |> Integer.to_string(16) |> String.pad_leading(4, "0"))

    "/proc/net/tcp"
    |> File.stream!()
    |> Enum.map(&String.split/1)
    |> Enum.count(&(String.ends_with?(Enum.at(&1, 2), remote) and Enum.at(&1, 3) == "06"))
  end

  defp counts, do: {length(Port.list()), length(Process.list())}
end
