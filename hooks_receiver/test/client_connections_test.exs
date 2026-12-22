defmodule HooksReceiver.ClientConnectionsTest do
  @moduledoc """
  Every webhook opens its own connections to other services. None of them may stay behind once
  the process that handled the webhook is gone.
  """

  use ExUnit.Case

  alias HooksReceiver.{LicenseClient, RepositoryClient}

  @calls 50

  setup do
    url = Application.get_env(:hooks_receiver, :repository_api_grpc)
    on_exit(fn -> Application.put_env(:hooks_receiver, :repository_api_grpc, url) end)

    GrpcMock.stub(RepositoryMock, :describe, fn request, _stream ->
      if request.repository_id == "slow", do: Process.sleep(3_500)

      %InternalApi.Repository.DescribeResponse{
        repository: %InternalApi.Repository.Repository{id: request.repository_id}
      }
    end)

    GrpcMock.stub(LicenseMock, :verify_license, fn _request, _stream ->
      %InternalApi.License.VerifyLicenseResponse{valid: true}
    end)

    assert {:ok, _} = RepositoryClient.describe("warm-up")
    assert {:ok, _} = LicenseClient.verify_license(use_cache?: false)
    Process.sleep(500)

    :ok
  end

  test "after successful calls" do
    assert_nothing_left(fn ->
      for _ <- 1..@calls do
        assert {:ok, %{id: "repo"}} = RepositoryClient.describe("repo")

        assert {:ok, %{valid: true}} =
                 fn -> LicenseClient.verify_license(use_cache?: false) end
                 |> Task.async()
                 |> Task.await()
      end
    end)
  end

  test "after calls that time out" do
    assert_nothing_left(fn ->
      in_parallel(fn -> assert {:error, _} = RepositoryClient.describe("slow") end)
      # The fake service is still answering the last calls.
      Process.sleep(1_000)
    end)
  end

  # A webhook that is refused stops its other calls, at any point of their work.
  test "after callers that are killed in the middle of a call" do
    assert_nothing_left(fn ->
      for delay <- 1..(@calls * 6) do
        {caller, monitor} = spawn_monitor(fn -> RepositoryClient.describe_repository("repo") end)
        wait_microseconds(delay * 10)
        Process.exit(caller, :kill)
        assert_receive {:DOWN, ^monitor, :process, ^caller, _reason}
      end
    end)
  end

  test "after calls to a service that is down" do
    Application.put_env(:hooks_receiver, :repository_api_grpc, "localhost:1")

    assert_nothing_left(fn ->
      in_parallel(fn -> assert {:error, _} = RepositoryClient.describe("repo") end)
    end)
  end

  test "a service that accepts connections and never answers doesn't slow down the others" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    working = Application.get_env(:hooks_receiver, :repository_api_grpc)

    Application.put_env(:hooks_receiver, :repository_api_grpc, "localhost:#{port}")
    stuck = for _ <- 1..5, do: Task.async(fn -> RepositoryClient.describe("repo") end)
    Process.sleep(200)

    Application.put_env(:hooks_receiver, :repository_api_grpc, working)
    {time, result} = :timer.tc(fn -> RepositoryClient.describe("repo") end)

    assert {:ok, %{id: "repo"}} = result
    assert time < 1_000_000
    assert Enum.all?(Task.await_many(stuck, 10_000), &match?({:error, _}, &1))

    :gen_tcp.close(listener)
  end

  defp wait_microseconds(time) do
    stop = System.monotonic_time(:microsecond) + time

    fn -> System.monotonic_time(:microsecond) end
    |> Stream.repeatedly()
    |> Enum.find(&(&1 >= stop))
  end

  defp in_parallel(fun) do
    1..@calls |> Enum.map(fn _ -> Task.async(fun) end) |> Task.await_many(10_000)
  end

  # A leak leaves at least one process, socket or stored term for each call.
  defp assert_nothing_left(fun) do
    before = usage()
    fun.()

    assert Enum.any?(1..50, fn _ ->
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
