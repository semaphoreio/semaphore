defmodule Projecthub.GrpcAdapterTest do
  @moduledoc """
  What the adapter does with an answer that breaks off, and with a large one.
  """
  use ExUnit.Case, async: true

  alias GRPC.Client.Adapters.Mint.StreamResponseProcess
  alias InternalApi.Repository.{DescribeManyRequest, DescribeManyResponse, Repository, RepositoryService}
  alias Projecthub.GrpcAdapter

  test "a call ends at once when the connection breaks before the request is sent completely" do
    # What the library reports in this case: the error, but not the end of the answer
    connection = connection(fn reader -> report(reader, :error, %Mint.TransportError{reason: :closed}) end)

    assert {time, {:error, %GRPC.RPCError{status: 14, message: "socket closed"}}} = call(connection)
    assert time < 1_000
  end

  test "an answer in many pieces arrives whole" do
    repositories = for i <- 1..2_000, do: %Repository{id: "r#{i}", name: String.duplicate("a", 500)}
    message = DescribeManyResponse.encode(%DescribeManyResponse{repositories: repositories})
    assert byte_size(message) > 1_000_000

    connection =
      connection(fn reader ->
        report(reader, :headers, [{"content-type", "application/grpc"}])
        for piece <- pieces(<<0, byte_size(message)::32, message::binary>>), do: report(reader, :data, piece)
        report(reader, :trailers, [{"grpc-status", "0"}])
        StreamResponseProcess.done(reader)
      end)

    assert {_time, {:ok, %DescribeManyResponse{repositories: ^repositories}}} = call(connection)
  end

  # In place of the process with the connection. Takes one request and reports what the test wants.
  defp connection(answer) do
    spawn_link(fn ->
      receive do
        {:"$gen_call", from, {:request, "POST", _path, _headers, _body, opts}} ->
          GenServer.reply(from, {:ok, %{request_ref: make_ref()}})
          answer.(opts[:stream_response_pid])
      end

      Process.sleep(:infinity)
    end)
  end

  defp report(reader, type, data), do: :ok = StreamResponseProcess.consume(reader, type, data)

  defp pieces(<<piece::binary-size(16_384), rest::binary>>), do: [piece | pieces(rest)]
  defp pieces(rest), do: [rest]

  defp call(connection) do
    channel = %GRPC.Channel{adapter: GrpcAdapter, scheme: "http", host: "service", port: 1}
    channel = %{channel | adapter_payload: %{conn_pid: connection}}
    start = System.monotonic_time(:millisecond)
    result = RepositoryService.Stub.describe_many(channel, %DescribeManyRequest{project_ids: ["p"]}, timeout: 5_000)

    {System.monotonic_time(:millisecond) - start, result}
  end
end
