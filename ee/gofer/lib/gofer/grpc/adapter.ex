defmodule Gofer.Grpc.Adapter do
  @moduledoc """
  The Mint adapter of the library, made fit for connections that break during a call.

  The library doesn't always report the end of the answer after an error, and the caller would
  wait until its time is over. So a process passes on what the connection reports, and ends the
  answer after an error. Only for calls with one answer.
  """

  use GenServer

  alias GRPC.Client.Adapters.Mint
  alias GRPC.Client.Adapters.Mint.{ConnectionProcess, StreamResponseProcess}
  alias GRPC.Client.Stream

  @behaviour GRPC.Client.Adapter

  @impl GRPC.Client.Adapter
  def send_request(stream = %{channel: channel, path: path}, message, opts) do
    {:ok, body, _size} = GRPC.Message.to_data(message, opts)
    headers = GRPC.Transport.HTTP2.client_headers_without_reserved(stream, opts)

    {:ok, reader} = StreamResponseProcess.start_link(stream, false)
    {:ok, relay} = GenServer.start_link(__MODULE__, reader)
    response = request(channel.adapter_payload.conn_pid, path, headers, body, relay)

    stream
    |> Stream.put_payload(:response, response)
    |> Stream.put_payload(:stream_response_pid, reader)
  end

  @impl GRPC.Client.Adapter
  defdelegate connect(channel, opts), to: Mint
  @impl GRPC.Client.Adapter
  defdelegate disconnect(channel), to: Mint
  @impl GRPC.Client.Adapter
  defdelegate receive_data(stream, opts), to: Mint
  @impl GRPC.Client.Adapter
  defdelegate send_headers(stream, opts), to: Mint
  @impl GRPC.Client.Adapter
  defdelegate send_data(stream, message, opts), to: Mint
  @impl GRPC.Client.Adapter
  defdelegate end_stream(stream), to: Mint
  @impl GRPC.Client.Adapter
  defdelegate cancel(stream), to: Mint

  defp request(connection, path, headers, body, relay) do
    ConnectionProcess.request(connection, "POST", path, headers, body, stream_response_pid: relay)
  catch
    # The connection was closed before the request
    :exit, {reason, {GenServer, :call, _args}} when reason != :timeout ->
      {:error, GRPC.RPCError.exception(GRPC.Status.unavailable(), "the connection is closed")}
  end

  # The reader ends when the caller has its answer or gives up, and this process with it
  @impl GenServer
  def init(reader) do
    Process.monitor(reader)
    {:ok, reader}
  end

  @impl GenServer
  def handle_call({:consume_response, :done}, _from, reader),
    do: {:reply, StreamResponseProcess.done(reader), reader}

  def handle_call({:consume_response, {type, data}}, _from, reader) do
    reply = StreamResponseProcess.consume(reader, type, data)
    if type == :error, do: StreamResponseProcess.done(reader)
    {:reply, reply, reader}
  end

  @impl GenServer
  def handle_info({:DOWN, _ref, :process, reader, _reason}, reader),
    do: {:stop, :normal, reader}
end
