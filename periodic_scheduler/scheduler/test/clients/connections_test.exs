defmodule Scheduler.Clients.ConnectionsTest do
  @moduledoc """
  Every call to another service opens a connection of its own. None of them may stay behind once
  the process that made the call is gone.
  """

  use ExUnit.Case

  alias Scheduler.Clients.{ProjecthubClient, RepositoryClient, WorkflowClient}
  alias Scheduler.FeatureHubProvider
  alias Test.BrokenService

  @grpc_port 50_063
  @calls 25
  @mocks [
    Test.MockFeatureService,
    Test.MockProjectService,
    Test.MockRepositoryService,
    Test.MockWorkflowService
  ]

  setup_all do
    GRPC.Server.start(@mocks, @grpc_port)
    on_exit(fn -> GRPC.Server.stop(@mocks) end)
  end

  setup do
    Test.Helpers.put_settings(
      mock_feature_service_response: "just_run",
      mock_project_service_response: "ok",
      mock_repository_service_response: "ok",
      mock_workflow_service_response: "ok"
    )

    connect_to("localhost:#{@grpc_port}")
    for call <- calls(), do: assert({:ok, _} = in_own_process(call))
    Process.sleep(500)

    :ok
  end

  test "after successful calls" do
    assert_nothing_left(fn ->
      for _ <- 1..@calls, call <- calls(), do: assert({:ok, _} = in_own_process(call))
    end)
  end

  test "after calls to a service that is down" do
    connect_to("localhost:1")
    assert_nothing_left(fn -> in_parallel(failing_calls()) end)
  end

  test "after calls to a service that closes the connection" do
    connect_to(BrokenService.start(:closes))
    assert_nothing_left(fn -> in_parallel(failing_calls()) end)
  end

  test "after calls to a service that says nothing" do
    connect_to(BrokenService.start(:silent))
    assert_nothing_left(fn -> in_parallel(failing_calls()) end)
  end

  test "after callers that are killed in the middle of a call" do
    assert_nothing_left(fn ->
      for delay <- 1..(@calls * 4), call <- calls() do
        {caller, monitor} = spawn_monitor(call)

        wait_microseconds(delay * 40)
        Process.exit(caller, :kill)
        assert_receive {:DOWN, ^monitor, :process, ^caller, _reason}
      end
    end)
  end

  defp calls do
    [fn -> FeatureHubProvider.provide_features("organization", []) end | failing_calls()]
  end

  defp failing_calls do
    [
      fn -> ProjecthubClient.describe("project") end,
      fn ->
        RepositoryClient.describe_revision("repository", reference: "main", commit_sha: "")
      end,
      fn -> WorkflowClient.schedule(%{triggered_by: :SCHEDULE}) end
    ]
  end

  defp in_own_process(call), do: call |> Task.async() |> Task.await(30_000)

  defp in_parallel(calls) do
    for(_ <- 1..5, call <- calls, do: Task.async(fn -> assert {:error, _} = call.() end))
    |> Task.await_many(30_000)
  end

  defp connect_to(address) do
    Test.Helpers.put_settings(
      feature_api_grpc_endpoint: address,
      projecthub_api_grpc_endpoint: address,
      repositoryhub_grpc_endpoint: address,
      workflow_api_grpc_endpoint: address
    )
  end

  defp wait_microseconds(time) do
    stop = System.monotonic_time(:microsecond) + time

    fn -> System.monotonic_time(:microsecond) end
    |> Stream.repeatedly()
    |> Enum.find(&(&1 >= stop))
  end

  # A leak leaves at least one process, port or stored term for each call
  defp assert_nothing_left(fun) do
    before = usage()
    fun.()

    assert Enum.any?(1..100, fn _ ->
             Process.sleep(100)
             Enum.all?(usage(), fn {key, count} -> count < before[key] + 5 end)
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
