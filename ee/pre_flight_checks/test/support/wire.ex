defmodule PreFlightChecks.Wire do
  @moduledoc """
  A gRPC caller that doesn't use the generated stubs: it writes and reads the bytes itself,
  so a test pins what callers receive, whatever library versions the service runs on.
  """

  import Bitwise

  @service "/InternalApi.PreFlightChecksHub.PreFlightChecksService/"
  @timeout 10_000

  def string(field, value), do: varint(field <<< 3 ||| 2) <> varint(byte_size(value)) <> value
  def int(field, value), do: varint(field <<< 3) <> varint(value)

  defp varint(value) when value < 0, do: varint(value + (1 <<< 64))
  defp varint(value) when value < 128, do: <<value>>
  defp varint(value), do: <<1::1, value::7>> <> varint(value >>> 7)

  @doc "Reads a message without knowing its type: a list of field numbers and values."
  def fields(""), do: []

  def fields(message) do
    {key, rest} = read_varint(message)

    case key &&& 7 do
      0 ->
        {value, rest} = read_varint(rest)
        [{key >>> 3, value} | fields(rest)]

      2 ->
        {size, rest} = read_varint(rest)
        {value, rest} = :erlang.split_binary(rest, size)
        [{key >>> 3, value} | fields(rest)]
    end
  end

  defp read_varint(<<0::1, value::7, rest::binary>>), do: {value, rest}

  defp read_varint(<<1::1, low::7, rest::binary>>) do
    {high, rest} = read_varint(rest)
    {high <<< 7 ||| low, rest}
  end

  def call(method, request), do: call_path(@service <> method, request)

  @doc "Sends one request. Returns the gRPC status, its message, and the bytes of the answer."
  def call_path(path, request) do
    options = [:binary, active: false, nodelay: true]
    {:ok, socket} = :gen_tcp.connect({127, 0, 0, 1}, 50_051, options)

    {headers, _state} =
      :cow_hpack.encode([
        {":method", "POST"},
        {":scheme", "http"},
        {":authority", "localhost"},
        {":path", path},
        {"content-type", "application/grpc"},
        {"te", "trailers"}
      ])

    :ok =
      :gen_tcp.send(socket, [
        "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n",
        :cow_http2.settings(%{}),
        :cow_http2.headers(1, :nofin, headers),
        :cow_http2.data(1, :fin, <<0, byte_size(request)::32, request::binary>>)
      ])

    answer = receive_answer(socket, "", %{body: "", headers: [], hpack: :cow_hpack.init()})
    :gen_tcp.close(socket)

    %{
      status: header(answer.headers, "grpc-status"),
      message: decode_message(header(answer.headers, "grpc-message")),
      body: unframe(answer.body)
    }
  end

  # Frames: 0 is data, 1 is headers, 4 is settings. The lowest flag bit ends the stream.
  defp receive_answer(socket, buffer, acc) do
    case buffer do
      <<size::24, type, flags, _stream::32, payload::binary-size(size), rest::binary>> ->
        acc = take_frame(type, payload, acc)
        if type == 4 and flags == 0, do: :ok = :gen_tcp.send(socket, :cow_http2.settings_ack())

        if type in [0, 1] and rem(flags, 2) == 1,
          do: acc,
          else: receive_answer(socket, rest, acc)

      _incomplete ->
        {:ok, data} = :gen_tcp.recv(socket, 0, @timeout)
        receive_answer(socket, buffer <> data, acc)
    end
  end

  defp take_frame(0, data, acc), do: %{acc | body: acc.body <> data}

  defp take_frame(1, block, acc) do
    {headers, hpack} = :cow_hpack.decode(block, acc.hpack)
    %{acc | headers: acc.headers ++ headers, hpack: hpack}
  end

  defp take_frame(_type, _payload, acc), do: acc

  defp header(headers, name) do
    case List.keyfind(headers, name, 0) do
      {_name, value} -> value
      nil -> nil
    end
  end

  # Servers may percent-encode the text of an error, and callers decode it.
  defp decode_message(nil), do: nil
  defp decode_message(message), do: URI.decode(message)

  defp unframe(""), do: nil
  defp unframe(<<0, size::32, message::binary-size(size)>>), do: message
end
