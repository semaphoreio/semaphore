defmodule Support.FakeS3 do
  @moduledoc """
  A storage server that gives the answers a test asks for and remembers the requests.

  An answer is `{status, body}`, `:close` (hang up without an answer) or a function that gets
  the request and returns one of these.
  """

  def start(answer) do
    {:ok, listener} =
      :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])

    {:ok, port} = :inet.port(listener)
    {:ok, requests} = Agent.start_link(fn -> [] end)
    pid = spawn_link(fn -> accept(listener, requests, answer) end)
    :ok = :gen_tcp.controlling_process(listener, pid)

    %{port: port, requests: requests}
  end

  def requests(server), do: server.requests |> Agent.get(& &1) |> Enum.reverse()

  @doc "The settings of a stream that sends its files to this server."
  def metadata(server) do
    %{bucket_name: "test-bucket", host: "localhost", port: server.port, scheme: "http://"}
  end

  def config(server) do
    Map.merge(metadata(server), %{access_key_id: "FAKE-KEY-ID", secret_access_key: "fake-secret"})
  end

  defp accept(listener, requests, answer) do
    {:ok, socket} = :gen_tcp.accept(listener)
    request = read(socket)
    Agent.update(requests, &[request | &1])
    reply(socket, request, answer)
    :gen_tcp.close(socket)
    accept(listener, requests, answer)
  end

  defp read(socket) do
    {head, rest} = read_head(socket, "")
    [first | lines] = String.split(head, "\r\n")
    [method, path, _version] = String.split(first, " ")

    headers =
      Map.new(lines, fn line ->
        [name, value] = String.split(line, ":", parts: 2)
        {String.downcase(name), String.trim(value)}
      end)

    length = headers |> Map.get("content-length", "0") |> String.to_integer()
    %{method: method, path: path, headers: headers, body: read_body(socket, rest, length)}
  end

  defp read_head(socket, data) do
    case String.split(data, "\r\n\r\n", parts: 2) do
      [head, rest] ->
        {head, rest}

      _ ->
        {:ok, more} = :gen_tcp.recv(socket, 0)
        read_head(socket, data <> more)
    end
  end

  defp read_body(_socket, data, length) when byte_size(data) >= length, do: data

  defp read_body(socket, data, length) do
    {:ok, more} = :gen_tcp.recv(socket, length - byte_size(data))
    data <> more
  end

  defp reply(_socket, _request, :close), do: :ok

  defp reply(socket, request, answer) when is_function(answer),
    do: reply(socket, request, answer.(request))

  defp reply(socket, request, {status, body}) do
    # The answer to a HEAD request has no body.
    body = if request.method == "HEAD", do: "", else: body

    :gen_tcp.send(socket, [
      "HTTP/1.1 #{status} Answer\r\ncontent-type: application/xml\r\n",
      "content-length: #{byte_size(body)}\r\nconnection: close\r\n\r\n",
      body
    ])
  end
end
