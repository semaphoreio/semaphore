defmodule Scouter.GRPC.MetricsInterceptorTest do
  use ExUnit.Case, async: false

  alias InternalApi.Scouter.{ListEventsRequest, SignalRequest}
  alias Scouter.GRPC.MetricsInterceptor

  setup do
    {:ok, socket} = :gen_udp.open(0, [:binary, active: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)

    :ok = Supervisor.terminate_child(Watchman, Watchman.Server)

    start_supervised!(%{
      id: :metrics_client,
      start: {Watchman.Server, :start_link, [[host: "127.0.0.1", port: port, prefix: "test"]]}
    })

    on_exit(fn -> {:ok, _} = Supervisor.restart_child(Watchman, Watchman.Server) end)
  end

  test "a successful call sends its duration and an OK count, named after the request" do
    assert call(%SignalRequest{}, fn _, _ -> :reply end) == :reply
    assert packet() =~ ~r/^tagged\.test\.no_tag\.no_tag\.no_tag\.scouter\.Signal:\d+\|ms$/
    assert packet() == "tagged.test.OK.no_tag.no_tag.scouter.Signal:1|c"

    assert call(%ListEventsRequest{}, fn _, _ -> :reply end) == :reply
    assert packet() =~ ~r/^tagged\.test\.no_tag\.no_tag\.no_tag\.scouter\.ListEvents:\d+\|ms$/
    assert packet() == "tagged.test.OK.no_tag.no_tag.scouter.ListEvents:1|c"
  end

  test "a refused call sends a count with its status and raises the same error" do
    error = GRPC.RPCError.exception(status: :invalid_argument, message: "refused")

    assert_raise GRPC.RPCError, "refused", fn ->
      call(%SignalRequest{}, fn _, _ -> raise error end)
    end

    assert packet() == "tagged.test.InvalidArgument.no_tag.no_tag.scouter.Signal:1|c"
  end

  defp call(request, next) do
    MetricsInterceptor.call(request, :stream, next, MetricsInterceptor.init([]))
  end

  defp packet do
    assert_receive {:udp, _socket, _ip, _port, packet}, 1_000
    packet
  end
end
