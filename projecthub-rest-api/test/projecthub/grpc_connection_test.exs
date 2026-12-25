defmodule Projecthub.GrpcConnectionTest do
  use ExUnit.Case

  alias GRPC.Client.Adapters.Gun.{ConnectionProcess, StreamResponseProcess}
  alias InternalApi.Projecthub.{ListRequest, ProjectService}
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

  test "a service that starts while the caller waits is reached" do
    listener = listen(0)
    {:ok, port} = :inet.port(listener)
    :ok = :gen_tcp.close(listener)

    caller = Task.async(fn -> GrpcConnection.connect("localhost:#{port}") end)
    refute Task.yield(caller, 1_500)

    listen(port)
    assert {:ok, _channel} = Task.await(caller, 3_000)
  end

  test "a connection that is closed as soon as it is open ends the call" do
    for close <- [&:gen_tcp.close/1, &reset/1] do
      listener = listen(0)
      {:ok, port} = :inet.port(listener)

      accept = fn -> with {:ok, socket} <- :gen_tcp.accept(listener), do: close.(socket) end
      start_supervised!({Task, fn -> accept |> Stream.repeatedly() |> Stream.run() end}, id: port)

      # Connecting may take 5 seconds. The time limit of the call itself is 30.
      calls = for _ <- 1..20, do: Task.async(fn -> list_projects("localhost:#{port}") end)
      assert calls |> Task.await_many(10_000) |> Enum.all?(&match?({:error, _reason}, &1))
    end

    assert eventually(fn -> open_connections() == 0 end)
  end

  test "an address where nobody answers leaves no socket behind" do
    port = port_without_answer()

    assert {:error, _reason} = GrpcConnection.connect("localhost:#{port}")
    assert eventually(fn -> client_processes() == 0 end)
  end

  test "nothing is left when the caller is killed while it waits for a connection" do
    for port <- [1, port_without_answer()] do
      caller = spawn(fn -> GrpcConnection.connect("localhost:#{port}") end)
      Process.sleep(300)
      Process.exit(caller, :kill)
    end

    assert eventually(fn -> client_processes() == 0 end, 300)
  end

  test "nothing is left when the caller is killed while the connection takes over its call" do
    test = self()

    caller =
      spawn(fn ->
        {:ok, channel} = GrpcConnection.connect(@endpoint)
        send(test, {:connected, channel.adapter_payload.conn_pid})
        receive do: (:call -> ProjectService.Stub.list(channel, %ListRequest{}, timeout: 30_000))
      end)

    assert_receive {:connected, connection}, 2_000
    :ok = :sys.suspend(connection)
    send(caller, :call)

    assert eventually(fn ->
             Process.info(connection, :message_queue_len) == {:message_queue_len, 1}
           end)

    Process.exit(caller, :kill)
    Process.sleep(100)
    if Process.alive?(connection), do: :sys.resume(connection)
    assert eventually(fn -> client_processes() == 0 end)
  end

  defp list_projects(endpoint) do
    with {:ok, channel} <- GrpcConnection.connect(endpoint) do
      ProjectService.Stub.list(channel, %ListRequest{}, timeout: 30_000)
    end
  end

  defp listen(port, opts \\ []) do
    {:ok, listener} = :gen_tcp.listen(port, [:binary, active: false, reuseaddr: true] ++ opts)
    listener
  end

  defp reset(socket) do
    :ok = :inet.setopts(socket, linger: {true, 0})
    :gen_tcp.close(socket)
  end

  # Nobody accepts here, so once the queue is full, a new connection gets no answer.
  defp port_without_answer do
    {:ok, port} = [backlog: 0] |> then(&listen(0, &1)) |> :inet.port()

    connect = fn -> :gen_tcp.connect(~c"localhost", port, [], 200) end
    assert eventually(fn -> connect.() == {:error, :timeout} end)

    port
  end

  # The connections of the client, with the processes that belong to them.
  defp client_processes do
    Enum.count(Process.list(), fn pid ->
      with {:dictionary, dictionary} <- Process.info(pid, :dictionary),
           {module, _function, _arity} <- dictionary[:"$initial_call"] do
        module in [:gun, ConnectionProcess, StreamResponseProcess]
      else
        _ -> false
      end
    end)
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
