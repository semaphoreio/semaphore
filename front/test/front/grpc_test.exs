defmodule Front.GrpcTest do
  use ExUnit.Case, async: true

  alias InternalApi.User.{DescribeRequest, UserService}

  setup do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    %{listener: listener, port: port, endpoint: "127.0.0.1:#{port}"}
  end

  test "a service that doesn't accept connections is an error after 5 seconds", ctx do
    :gen_tcp.close(ctx.listener)

    {time, result} = :timer.tc(fn -> Front.Grpc.connect(ctx.endpoint) end)

    assert result == {:error, "Error when opening connection: :timeout"}
    assert_in_delta time, 5_100_000, 500_000
  end

  test "a service that accepts connections and says nothing is an error of the call", ctx do
    {time, result} = :timer.tc(fn -> Front.Grpc.connect(ctx.endpoint) end)

    assert {:ok, channel} = result
    assert time < 1_000_000
    assert {:error, %GRPC.RPCError{status: 4}} = describe_user(channel, timeout: 300)
  end

  test "an answer is waited for twice as long as the time limit the service gets", ctx do
    {:ok, channel} = Front.Grpc.connect(ctx.endpoint)
    {time, result} = :timer.tc(fn -> describe_user(channel, timeout: 1_000) end)

    assert {:error, %GRPC.RPCError{status: 4}} = result
    assert_in_delta time, 2_000_000, 500_000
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

    assert {:ok, %GRPC.Channel{}} = Front.Grpc.connect(ctx.endpoint)
    assert_received :listening
  end

  test "a call on a connection that the service closes is an error at once", ctx do
    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(ctx.listener)
      {:ok, _request} = :gen_tcp.recv(socket, 0)
      Process.sleep(200)
      :gen_tcp.close(socket)
      Process.sleep(:infinity)
    end)

    {:ok, channel} = Front.Grpc.connect(ctx.endpoint)
    {time, result} = :timer.tc(fn -> describe_user(channel, timeout: 5_000) end)

    assert {:error, %GRPC.RPCError{}} = result
    assert time < 1_000_000
  end

  defp describe_user(channel, opts),
    do: UserService.Stub.describe(channel, %DescribeRequest{user_id: "1"}, opts)
end
