defmodule BranchHub.Wire do
  @moduledoc """
  A gRPC caller that doesn't use the generated stubs: it writes and reads the bytes itself,
  so a test pins what callers receive, whatever library versions the service runs on.
  """

  import Bitwise

  @service "/InternalApi.Branch.BranchService/"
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
    {:ok, conn} = :gun.open({127, 0, 0, 1}, 50_051, %{protocols: [:http2]})
    {:ok, :http2} = :gun.await_up(conn, @timeout)

    headers = [{"content-type", "application/grpc"}, {"te", "trailers"}]
    body = <<0, byte_size(request)::32, request::binary>>
    stream = :gun.post(conn, path, headers, body)

    answer = receive_answer(conn, stream, %{body: "", headers: []})
    :gun.close(conn)

    %{
      status: header(answer.headers, "grpc-status"),
      message: header(answer.headers, "grpc-message"),
      body: unframe(answer.body)
    }
  end

  defp receive_answer(conn, stream, acc) do
    case :gun.await(conn, stream, @timeout) do
      {:response, :fin, _http_status, headers} ->
        %{acc | headers: headers}

      {:response, :nofin, _http_status, headers} ->
        receive_answer(conn, stream, %{acc | headers: headers})

      {:data, :nofin, data} ->
        receive_answer(conn, stream, %{acc | body: acc.body <> data})

      {:data, :fin, data} ->
        %{acc | body: acc.body <> data}

      {:trailers, trailers} ->
        %{acc | headers: acc.headers ++ trailers}
    end
  end

  defp header(headers, name) do
    case List.keyfind(headers, name, 0) do
      {_name, value} -> value
      nil -> nil
    end
  end

  defp unframe(""), do: nil
  defp unframe(<<0, size::32, message::binary-size(size)>>), do: message
end
