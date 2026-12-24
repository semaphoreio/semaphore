defmodule RepositoryHub.FakeHttpServer do
  @moduledoc """
  A plain HTTP/1.1 server for tests that go through the real HTTP libraries.

  Header names leave it exactly as the test writes them. The handler gets the request and
  returns `{status, headers, body}`, or `:close` to cut the connection without an answer.
  """

  import ExUnit.Callbacks, only: [start_supervised!: 1]

  @doc "Starts the server for the current test and returns its address."
  def start(handler) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, backlog: 100])
    {:ok, port} = :inet.port(listener)

    start_supervised!({Task, fn -> accept(listener, handler) end})

    "http://localhost:#{port}"
  end

  defp accept(listener, handler) do
    with {:ok, socket} <- :gen_tcp.accept(listener) do
      pid = spawn(fn -> receive(do: (:serve -> serve(socket, handler))) end)
      :ok = :gen_tcp.controlling_process(socket, pid)
      send(pid, :serve)
      accept(listener, handler)
    end
  end

  defp serve(socket, handler) do
    with {:ok, request} <- read_request(socket) do
      respond(socket, handler.(request))
    end

    :gen_tcp.close(socket)
  end

  defp respond(_socket, :close), do: :ok

  defp respond(socket, {status, headers, body}) do
    body = if is_binary(body), do: body, else: Jason.encode!(body)
    headers = headers ++ [{"Content-Length", byte_size(body)}, {"Connection", "close"}]
    lines = Enum.map(headers, fn {name, value} -> "#{name}: #{value}\r\n" end)

    :gen_tcp.send(socket, ["HTTP/1.1 #{status} Status\r\n", lines, "\r\n", body])
  end

  defp read_request(socket, data \\ "") do
    case String.split(data, "\r\n\r\n", parts: 2) do
      [head, body] ->
        request = parse(head)
        length = request.headers |> Map.get("content-length", "0") |> String.to_integer()
        {:ok, %{request | body: read_body(socket, body, length)}}

      _ ->
        with {:ok, more} <- :gen_tcp.recv(socket, 0, 5_000), do: read_request(socket, data <> more)
    end
  end

  defp read_body(_socket, body, length) when byte_size(body) >= length, do: body

  defp read_body(socket, body, length) do
    {:ok, more} = :gen_tcp.recv(socket, 0, 5_000)
    read_body(socket, body <> more, length)
  end

  defp parse(head) do
    [line | headers] = String.split(head, "\r\n")
    [method, target, _version] = String.split(line, " ")
    uri = URI.parse(target)

    headers =
      Map.new(headers, fn header ->
        [name, value] = String.split(header, ":", parts: 2)
        {String.downcase(name), String.trim(value)}
      end)

    %{method: method, path: uri.path, query: URI.decode_query(uri.query || ""), headers: headers, body: ""}
  end
end
