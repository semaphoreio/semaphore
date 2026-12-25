defmodule Projecthub.GrpcAdapter do
  @moduledoc """
  The Mint adapter of the library, made fit for connections that break and for large answers.

  The library doesn't always report the end of the answer after an error, and the caller would
  wait until its time is over. It also copies all it has with every piece that arrives. So a
  process keeps the pieces, hands them over joined, once, and ends the answer after an error.

  Only for calls with one answer. Its process ends with the process that makes the call, so that
  one must not live on, see `Projecthub.GrpcConnection`.
  """

  use GenServer

  alias GRPC.Client.Adapters.Mint
  alias GRPC.Client.Adapters.Mint.{ConnectionProcess, StreamResponseProcess}
  alias GRPC.Client.Stream

  @behaviour GRPC.Client.Adapter

  # Larger frames would be put together from the packets in the same costly way.
  @client_settings [initial_window_size: 8_000_000, max_frame_size: 16_384]

  @impl GRPC.Client.Adapter
  def connect(channel, opts), do: Mint.connect(channel, Keyword.put(opts, :client_settings, @client_settings))

  @impl GRPC.Client.Adapter
  def send_request(%{channel: channel, path: path} = stream, message, opts) do
    {:ok, body, _size} = GRPC.Message.to_data(message, opts)
    headers = GRPC.Transport.HTTP2.client_headers_without_reserved(stream, opts)

    {:ok, reader} = StreamResponseProcess.start_link(stream, false)
    {:ok, collector} = GenServer.start_link(__MODULE__, reader)

    response =
      ConnectionProcess.request(channel.adapter_payload.conn_pid, "POST", path, headers, body,
        stream_response_pid: collector
      )

    stream
    |> Stream.put_payload(:response, response)
    |> Stream.put_payload(:stream_response_pid, reader)
  end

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

  @impl GenServer
  def init(reader), do: {:ok, {reader, []}}

  @impl GenServer
  def handle_call({:consume_response, {:data, data}}, _from, {reader, pieces}),
    do: {:reply, :ok, {reader, [data | pieces]}}

  # Headers, trailers, an error or the end. The connection doesn't wait for the reader, which
  # needs a while to decode a large answer.
  def handle_call({:consume_response, _other} = message, from, {reader, pieces}) do
    GenServer.reply(from, :ok)

    if pieces != [] do
      answer = pieces |> Enum.reverse() |> IO.iodata_to_binary()
      hand_over(reader, {:consume_response, {:data, answer}})
    end

    hand_over(reader, message)

    if match?({:consume_response, {:error, _reason}}, message),
      do: hand_over(reader, {:consume_response, :done})

    {:noreply, {reader, []}}
  end

  defp hand_over(reader, message) do
    GenServer.call(reader, message, :infinity)
  catch
    # The caller doesn't wait for the answer any more
    :exit, _reason -> :ok
  end
end
