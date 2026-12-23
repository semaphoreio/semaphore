defmodule Dashboardhub.FakeEndpoint do
  @moduledoc """
  A local HTTP server that sends every request it gets to the test process.
  """

  def start(owner) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, packet: :raw, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    {:ok, _pid} = Task.start_link(fn -> accept(listener, owner) end)
    port
  end

  defp accept(listener, owner) do
    {:ok, socket} = :gen_tcp.accept(listener)
    {head, body} = read(socket, "")
    send(owner, {:http_request, head, body})
    answer = ~s({"id":"1"})

    :gen_tcp.send(socket, [
      "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\nconnection: close\r\n",
      "content-length: #{byte_size(answer)}\r\n\r\n",
      answer
    ])

    :gen_tcp.close(socket)
    accept(listener, owner)
  end

  defp read(socket, buffer) do
    with [head, body] <- String.split(buffer, "\r\n\r\n", parts: 2),
         [_, size] <- Regex.run(~r/content-length: *(\d+)/i, head),
         true <- byte_size(body) >= String.to_integer(size) do
      {head, body}
    else
      _ ->
        {:ok, data} = :gen_tcp.recv(socket, 0, 5_000)
        read(socket, buffer <> data)
    end
  end
end
