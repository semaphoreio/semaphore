defmodule Guard.Grpc.ConnectionTest do
  use ExUnit.Case, async: true

  alias GRPC.Client.Adapters.Mint.StreamResponseProcess
  alias Guard.Grpc.Connection
  alias InternalApi.User.{DescribeRequest, UserService}

  @no_connection {:error, "Error when opening connection: :timeout"}

  setup do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    %{listener: listener, port: port, endpoint: "127.0.0.1:#{port}"}
  end

  test "a service that doesn't accept connections is an error after 5 seconds", ctx do
    :gen_tcp.close(ctx.listener)

    {time, result} = :timer.tc(fn -> Connection.connect(ctx.endpoint) end)

    assert result == @no_connection
    assert_in_delta time, 5_000_000, 500_000
    refute_receive _
  end

  test "a service that accepts connections and says nothing is an error too", ctx do
    {time, result} = :timer.tc(fn -> Connection.connect(ctx.endpoint) end)

    # The connection is there, so it is the call that ends.
    assert {:ok, channel} = result
    assert time < 1_000_000

    assert {:error, %GRPC.RPCError{status: 4}} = describe_user(channel, timeout: 300)
  end

  test "a service that accepts connections again after a while gets the call", ctx do
    :gen_tcp.close(ctx.listener)
    test = self()

    spawn_link(fn ->
      Process.sleep(1_000)
      {:ok, _listener} = :gen_tcp.listen(ctx.port, [:binary, active: false, reuseaddr: true])
      send(test, :listening)
      Process.sleep(:infinity)
    end)

    assert {:ok, %GRPC.Channel{}} = Connection.connect(ctx.endpoint)
    assert_received :listening
  end

  test "a call on a connection that the service closes is an error", ctx do
    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(ctx.listener)
      {:ok, _request} = :gen_tcp.recv(socket, 0)
      Process.sleep(200)
      :gen_tcp.close(socket)
      Process.sleep(:infinity)
    end)

    {:ok, channel} = Connection.connect(ctx.endpoint)

    assert {:error, %GRPC.RPCError{status: 14, message: "the connection is closed"}} =
             describe_user(channel, timeout: 5_000)

    assert {:error, %GRPC.RPCError{status: 14}} = describe_user(channel, timeout: 5_000)
  end

  test "a call ends at once when the connection breaks while the request is sent", ctx do
    {:ok, channel} = Connection.connect(ctx.endpoint)

    # In place of the connection, because only one moment of a break shows it.
    connection =
      spawn_link(fn ->
        receive do
          {:"$gen_call", from, {:request, _method, _path, _headers, _body, opts}} ->
            GenServer.reply(from, {:ok, %{request_ref: make_ref()}})
            error = %Mint.TransportError{reason: :closed}
            :ok = StreamResponseProcess.consume(opts[:stream_response_pid], :error, error)
        end

        Process.sleep(:infinity)
      end)

    channel = put_in(channel.adapter_payload.conn_pid, connection)
    {time, result} = :timer.tc(fn -> describe_user(channel, timeout: 5_000) end)

    assert {:error, %GRPC.RPCError{status: 14, message: "socket closed"}} = result
    assert time < 1_000_000
  end

  test "the caller has no new links and handles exits as before", ctx do
    before = Process.info(self(), [:links, :trap_exit, :monitors])

    {:ok, channel} = Connection.connect(ctx.endpoint)
    describe_user(channel, timeout: 100)

    assert Process.info(self(), [:links, :trap_exit, :monitors]) == before
    refute_receive _
  end

  test "the connection ends with the caller", ctx do
    {caller, monitor} =
      spawn_monitor(fn -> {:ok, _channel} = Connection.connect(ctx.endpoint) end)

    {:ok, socket} = :gen_tcp.accept(ctx.listener)
    assert_receive {:DOWN, ^monitor, :process, ^caller, :normal}, 1_000

    assert ended?(socket)
  end

  test "a connection that isn't needed any more ends before the caller", ctx do
    {:ok, channel} = Connection.connect(ctx.endpoint)
    {:ok, socket} = :gen_tcp.accept(ctx.listener)

    assert Connection.disconnect(channel) == :ok

    assert ended?(socket)
    assert {:error, %GRPC.RPCError{status: 14}} = describe_user(channel, timeout: 5_000)
  end

  test "a closed connection doesn't keep its local port in use", ctx do
    test = self()

    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(ctx.listener)
      wait_for_close(socket)
      :gen_tcp.close(socket)
      send(test, :closed)
    end)

    assert {:ok, _channel} =
             fn -> Connection.connect(ctx.endpoint) end |> Task.async() |> Task.await()

    assert_receive :closed, 1_000
    assert ports_in_time_wait(ctx.port) == []
  end

  test "a caller that is stopped during a call leaves nothing behind", ctx do
    test = self()

    caller =
      spawn(fn ->
        {:ok, channel} = Connection.connect(ctx.endpoint)
        send(test, {:owner, channel.interceptors[Connection]})
        describe_user(channel, timeout: 60_000)
      end)

    assert_receive {:owner, owner}, 1_000
    {:ok, socket} = :gen_tcp.accept(ctx.listener)
    # the call and the connection
    assert wait_for(fn -> length(links(owner)) == 2 end)
    processes = [owner | links(owner)]

    Process.exit(caller, :shutdown)

    assert ended?(socket)
    assert wait_for(fn -> not Enum.any?(processes, &Process.alive?/1) end)
  end

  test "a request that can't be sent raises in the caller", ctx do
    {:ok, channel} = Connection.connect(ctx.endpoint)

    assert_raise Protobuf.InvalidError, fn ->
      UserService.Stub.describe(channel, %DescribeRequest{user_id: nil})
    end
  end

  defp describe_user(channel, opts),
    do: UserService.Stub.describe(channel, %DescribeRequest{user_id: "1"}, opts)

  defp links(pid) do
    case Process.info(pid, :links) do
      {:links, links} -> links
      nil -> []
    end
  end

  defp ended?(socket) do
    case :gen_tcp.recv(socket, 0, 2_000) do
      {:ok, _data} -> ended?(socket)
      {:error, reason} -> reason in [:closed, :econnreset]
    end
  end

  defp wait_for(condition, tries \\ 100) do
    cond do
      condition.() ->
        true

      tries == 0 ->
        false

      true ->
        Process.sleep(20)
        wait_for(condition, tries - 1)
    end
  end

  defp wait_for_close(socket) do
    with {:ok, _data} <- :gen_tcp.recv(socket, 0), do: wait_for_close(socket)
  end

  # The local ports that a connection to this port held, and that can't be used for a minute.
  defp ports_in_time_wait(port) do
    remote_port = ":" <> (port |> Integer.to_string(16) |> String.pad_leading(4, "0"))

    for line <- "/proc/net/tcp" |> File.read!() |> String.split("\n"),
        [_number, local, remote, "06" | _rest] <- [String.split(line)],
        String.ends_with?(remote, remote_port),
        do: local
  end
end
