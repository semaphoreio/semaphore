defmodule InternalClients.Common.GrpcConnectionTest do
  @moduledoc """
  Each call opens a connection of its own, and nothing of it stays behind.
  """

  use ExUnit.Case

  alias GRPC.Client.Adapters.Gun.{ConnectionProcess, StreamResponseProcess}
  alias InternalApi.Feature.{FeatureService, ListOrganizationFeaturesRequest}
  alias InternalClients.Common.GrpcConnection

  @backend "127.0.0.1:50052"
  @port 50_052

  setup do
    assert eventually(fn -> left_behind() == {0, 0} end)
    :ok
  end

  test "nothing is left after calls that succeed and calls that fail" do
    GrpcMock.stub(FeatureMock, :list_organization_features, fn
      %{org_id: "known"}, _ -> %InternalApi.Feature.ListOrganizationFeaturesResponse{}
      _, _ -> raise GRPC.RPCError, status: :not_found, message: "no"
    end)

    on_exit(&Support.Stubs.Feature.Grpc.init/0)

    for _ <- 1..25 do
      assert {:ok, _} = GrpcConnection.with_channel(@backend, &features(&1, "known"))
      assert {:error, _} = GrpcConnection.with_channel(@backend, &features(&1, "unknown"))
      assert {:ok, _} = GrpcConnection.with_channel!(@backend, &features(&1, "known"))
    end

    assert eventually(fn -> left_behind() == {0, 0} end)
    assert eventually(fn -> client_processes() == 0 end)
  end

  test "a caller that needs the connection crashes without one" do
    assert_raise MatchError, fn ->
      GrpcConnection.with_channel!("localhost:1", fn _channel -> :connected end)
    end
  end

  test "nothing is left when the backend can't be reached" do
    # one address refuses the connection, at the other one nobody answers
    results =
      ["localhost:1", "192.0.2.1:50051"]
      |> Enum.map(fn endpoint ->
        Task.async(fn -> GrpcConnection.with_channel(endpoint, fn _ -> :connected end) end)
      end)
      |> Task.await_many(10_000)

    assert results == [{:error, :timeout}, {:error, :timeout}]
    assert eventually(fn -> client_processes() == 0 end)
  end

  test "a backend that starts while the caller waits is reached" do
    listener = listen(0)
    {:ok, port} = :inet.port(listener)
    :ok = :gen_tcp.close(listener)

    call = fn -> GrpcConnection.with_channel("localhost:#{port}", fn _ -> :connected end) end
    caller = Task.async(call)
    refute Task.yield(caller, 1_500)

    listen(port)
    assert Task.await(caller, 3_000) == :connected
  end

  test "a connection that is dropped as soon as it is open ends the call" do
    listener = listen(0)
    {:ok, port} = :inet.port(listener)
    drop = fn -> with {:ok, socket} <- :gen_tcp.accept(listener), do: :gen_tcp.close(socket) end
    start_supervised!({Task, fn -> drop |> Stream.repeatedly() |> Stream.run() end})

    call = &features(&1, "org")

    for _ <- 1..40 do
      caller = Task.async(fn -> GrpcConnection.with_channel("localhost:#{port}", call) end)
      assert {:error, %GRPC.RPCError{}} = Task.await(caller, 3_000)
    end

    assert eventually(fn -> client_processes() == 0 end)
  end

  test "nothing is left when a call takes too long" do
    test = self()

    call = fn ->
      GrpcConnection.with_channel(@backend, fn _channel ->
        send(test, {:connected, left_behind()})
        Process.sleep(:infinity)
      end)
    end

    assert Wormhole.capture(call, timeout: 500) == {:error, {:timeout, 500}}
    assert_received {:connected, {1, 1}}
    assert eventually(fn -> left_behind() == {0, 0} end)
  end

  test "no connection is left when the caller is killed" do
    test = self()

    caller =
      spawn(fn ->
        GrpcConnection.with_channel(@backend, fn _channel ->
          send(test, :connected)
          Process.sleep(:infinity)
        end)
      end)

    assert_receive :connected, 5_000
    Process.exit(caller, :kill)
    assert eventually(fn -> left_behind() == {0, 0} end)
  end

  test "no connection is left when callers are killed at any moment of a call" do
    for delay <- 0..199 do
      caller =
        spawn(fn ->
          GrpcConnection.with_channel(@backend, &features(&1, "org"))
        end)

      Process.sleep(rem(delay, 8))
      Process.exit(caller, :kill)
    end

    assert eventually(fn -> left_behind() == {0, 0} end)
    assert eventually(fn -> client_processes() == 0 end)
  end

  test "nothing is left when the caller is killed while it waits for a dead backend" do
    # one address refuses the connection, at the other one nobody answers
    for endpoint <- ["localhost:1", "192.0.2.1:50051"] do
      caller = spawn(fn -> GrpcConnection.with_channel(endpoint, fn _ -> :ok end) end)
      assert eventually(fn -> match?([process: _], monitored_by(caller)) end)
      [process: owner] = monitored_by(caller)

      Process.exit(caller, :kill)
      assert eventually(fn -> not Process.alive?(owner) end, 140)
      assert eventually(fn -> client_processes() == 0 end)
    end
  end

  # Erasing a persistent term makes the VM look at every process, so a call must not need one.
  test "a connection stores nothing that the whole VM shares" do
    stored = stored()
    assert GrpcConnection.with_channel(@backend, fn _channel -> stored() end) == stored
  end

  test "an exception in the call reaches the caller, and nothing is left" do
    assert_raise RuntimeError, "in the call", fn ->
      GrpcConnection.with_channel(@backend, fn _channel -> raise "in the call" end)
    end

    assert eventually(fn -> left_behind() == {0, 0} end)
  end

  defp features(channel, org_id) do
    request = %ListOrganizationFeaturesRequest{org_id: org_id}
    FeatureService.Stub.list_organization_features(channel, request, timeout: 30_000)
  end

  defp monitored_by(pid), do: pid |> Process.info(:monitors) |> elem(1)

  defp listen(port) do
    {:ok, listener} = :gen_tcp.listen(port, [:binary, active: false, reuseaddr: true])
    listener
  end

  # processes that hold a connection, and open sockets to the backend
  defp left_behind do
    {length(connections()),
     Enum.count(Port.list(), &match?({:ok, {_, @port}}, :inet.peername(&1)))}
  end

  # keys of the persistent terms that belong to gRPC
  defp stored do
    for {key, _} <- :persistent_term.get(), inspect(key) =~ "GRPC", do: key
  end

  defp connections, do: started_by([ConnectionProcess])

  # The fake backend runs in the same VM, so count only what belongs to the client.
  defp client_processes do
    length(started_by([ConnectionProcess, StreamResponseProcess, :gun]))
  end

  defp started_by(modules) do
    Enum.filter(Process.list(), fn pid ->
      with {:dictionary, dictionary} <- Process.info(pid, :dictionary),
           {module, _, _} <- dictionary[:"$initial_call"] do
        module in modules
      else
        _ -> false
      end
    end)
  end

  defp eventually(check, attempts \\ 40) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
