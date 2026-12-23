defmodule Projecthub.GrpcConnectionTest do
  use ExUnit.Case

  alias Projecthub.GrpcConnection

  @endpoint "localhost:50051"

  test "the connection stays open while the caller runs, and is closed when it ends" do
    caller = start_caller()
    assert_receive {:connected, connection}
    assert Process.alive?(connection)

    send(caller, :stop)
    assert_closed(connection)
  end

  test "the connection is closed when the caller is killed" do
    caller = start_caller()
    assert_receive {:connected, connection}

    Process.exit(caller, :kill)
    assert_closed(connection)
  end

  test "a caller that closes the connection itself does no harm" do
    test = self()

    spawn(fn ->
      {:ok, channel} = GrpcConnection.connect(@endpoint)
      send(test, {:connected, channel.adapter_payload.conn_pid})
      GrpcConnection.disconnect(channel)
    end)

    assert_receive {:connected, connection}
    assert_closed(connection)
  end

  test "a connection is not published to the whole VM" do
    before = :persistent_term.info().count
    caller = start_caller()
    assert_receive {:connected, _connection}

    assert :persistent_term.info().count == before
    send(caller, :stop)
  end

  test "requests leave no connection behind" do
    assert eventually(fn -> open_connections() == 0 end)

    for _ <- 1..20 do
      HTTPoison.get!("http://localhost:4000/api/v1alpha/projects", [
        {"x-semaphore-org-id", "11111111-1111-4111-8111-111111111111"},
        {"x-semaphore-user-id", "22222222-2222-4222-8222-222222222222"},
        {"x-request-id", "1"}
      ])
    end

    assert eventually(fn -> open_connections() == 0 end)
  end

  test "returns the error when nothing listens on the endpoint" do
    assert {:error, _reason} = GrpcConnection.connect("localhost:1")
    assert eventually(fn -> open_connections() == 0 end)
  end

  defp start_caller do
    test = self()

    spawn(fn ->
      {:ok, channel} = GrpcConnection.connect(@endpoint)
      send(test, {:connected, channel.adapter_payload.conn_pid})

      receive do
        :stop -> :ok
      end
    end)
  end

  defp assert_closed(connection) do
    ref = Process.monitor(connection)
    assert_receive {:DOWN, ^ref, :process, ^connection, _reason}, 2_000
  end

  defp open_connections do
    DynamicSupervisor.count_children(GRPC.Client.Supervisor).active
  end

  defp eventually(check, attempts \\ 100) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(20) && eventually(check, attempts - 1)
    end
  end
end
