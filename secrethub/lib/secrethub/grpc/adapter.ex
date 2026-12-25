defmodule Secrethub.Grpc.Adapter do
  @moduledoc """
  The Mint adapter, for calls with one answer that may be large.

  The library joins every frame of an answer to all the frames before it, and copies them each
  time. Here the frames are collected and handed over as one, when the answer is complete.

  It also doesn't always report the end of an answer after an error, for example when the
  connection breaks while the request is sent. The caller would wait for its whole time limit,
  so here an error ends the answer.
  """

  @behaviour GRPC.Client.Adapter

  use GenServer

  alias GRPC.Client.Adapters.Mint
  alias GRPC.Client.Adapters.Mint.{ConnectionProcess, StreamResponseProcess}
  alias GRPC.Client.Stream
  alias GRPC.Transport.HTTP2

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

  @impl GRPC.Client.Adapter
  def send_request(stream = %{channel: channel}, message, opts) do
    {:ok, data, _length} = GRPC.Message.to_data(message, opts)
    headers = HTTP2.client_headers_without_reserved(stream, opts)

    {:ok, answer} = StreamResponseProcess.start_link(stream, opts[:return_headers] == true)
    {:ok, collector} = start_link(answer)

    response =
      ConnectionProcess.request(
        channel.adapter_payload.conn_pid,
        "POST",
        stream.path,
        headers,
        data,
        stream_response_pid: collector
      )

    stream
    |> Stream.put_payload(:response, response)
    |> Stream.put_payload(:stream_response_pid, answer)
  end

  def start_link(answer), do: GenServer.start_link(__MODULE__, answer)

  @impl GenServer
  def init(answer), do: {:ok, {answer, []}}

  # What the connection still reports after an error is of no use
  @impl GenServer
  def handle_call({:consume_response, _any}, _from, :ended), do: {:reply, :ok, :ended}

  def handle_call({:consume_response, {:error, reason}}, _from, {answer, _frames}) do
    reply = StreamResponseProcess.consume(answer, :error, reason)
    StreamResponseProcess.done(answer)
    {:reply, reply, :ended}
  end

  def handle_call({:consume_response, {:data, data}}, _from, {answer, frames}) do
    {:reply, :ok, {answer, [frames, data]}}
  end

  def handle_call({:consume_response, {:trailers, trailers}}, _from, {answer, frames}) do
    hand_over(answer, frames)
    {:reply, StreamResponseProcess.consume(answer, :trailers, trailers), {answer, []}}
  end

  def handle_call({:consume_response, {type, value}}, _from, {answer, frames}) do
    {:reply, StreamResponseProcess.consume(answer, type, value), {answer, frames}}
  end

  def handle_call({:consume_response, :done}, _from, {answer, frames}) do
    hand_over(answer, frames)
    {:stop, :normal, StreamResponseProcess.done(answer), {answer, []}}
  end

  defp hand_over(_answer, []), do: :ok

  defp hand_over(answer, frames) do
    StreamResponseProcess.consume(answer, :data, IO.iodata_to_binary(frames))
  end
end
