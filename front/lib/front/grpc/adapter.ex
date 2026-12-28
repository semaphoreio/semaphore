defmodule Front.Grpc.Adapter do
  @moduledoc """
  The Mint adapter of the library, made fit for large answers and for connections that break.

  The library's reader joins what it has with every piece that arrives, and copies all of it
  each time. Here a process keeps the pieces, and the reader gets them joined, once. An error
  always ends the answer.
  """

  use GenServer

  alias GRPC.Client.Adapters.Mint
  alias GRPC.Client.Adapters.Mint.{ConnectionProcess, StreamResponseProcess}

  @behaviour GRPC.Client.Adapter

  # Larger frames would be put together from the packets in the same costly way.
  @client_settings [initial_window_size: 8_000_000, max_frame_size: 16_384]

  @impl GRPC.Client.Adapter
  def connect(channel, opts),
    do: Mint.connect(channel, Keyword.put(opts, :client_settings, @client_settings))

  @impl GRPC.Client.Adapter
  def send_request(stream = %{channel: channel, path: path}, message, opts) do
    {:ok, body, _size} = GRPC.Message.to_data(message, opts)
    headers = GRPC.Transport.HTTP2.client_headers_without_reserved(stream, opts)

    {:ok, reader} = StreamResponseProcess.start_link(stream, false)
    {:ok, collector} = GenServer.start_link(__MODULE__, reader)

    response =
      ConnectionProcess.request(channel.adapter_payload.conn_pid, "POST", path, headers, body,
        stream_response_pid: collector
      )

    stream
    |> GRPC.Client.Stream.put_payload(:response, response)
    |> GRPC.Client.Stream.put_payload(:stream_response_pid, reader)
  end

  @impl GRPC.Client.Adapter
  defdelegate disconnect(channel), to: Mint

  # The service gets the time limit of the call and ends the call itself when it is over. Waiting
  # twice as long here leaves time for that answer, and for services that ignore the limit.
  @impl GRPC.Client.Adapter
  def receive_data(stream, opts) do
    case opts[:timeout] do
      limit when is_number(limit) -> Mint.receive_data(stream, put_in(opts[:timeout], 2 * limit))
      _none -> Mint.receive_data(stream, opts)
    end
  end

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
  def handle_call(message = {:consume_response, _other}, from, {reader, pieces}) do
    GenServer.reply(from, :ok)

    if pieces != [] do
      answer = pieces |> Enum.reverse() |> IO.iodata_to_binary()
      hand_over(reader, {:consume_response, {:data, answer}})
    end

    hand_over(reader, message)

    # The library doesn't always add this after an error, and then the caller would wait for its
    # whole timeout.
    if match?({:consume_response, {:error, _reason}}, message),
      do: hand_over(reader, {:consume_response, :done})

    {:noreply, {reader, []}}
  end

  defp hand_over(reader, message) do
    GenServer.call(reader, message, :infinity)
  catch
    # The caller has stopped waiting for the answer.
    :exit, _reason -> :ok
  end
end
