defmodule Test.BrokenService do
  @moduledoc "Services that don't answer: each one in another way."

  @doc "Returns the address of a service that refuses, closes or ignores each connection."
  def start(:refuses), do: "localhost:1"

  def start(:closes) do
    listen(fn socket -> :gen_tcp.close(socket) end)
  end

  def start(:silent) do
    listen(fn socket -> spawn_link(fn -> read_until_closed(socket) end) end)
  end

  defp read_until_closed(socket) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, _data} -> read_until_closed(socket)
      {:error, _reason} -> :gen_tcp.close(socket)
    end
  end

  defp listen(handle) do
    test = self()

    spawn_link(fn ->
      {:ok, listener} =
        :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, backlog: 100])

      {:ok, port} = :inet.port(listener)
      send(test, {:listening, port})
      accept(listener, handle)
    end)

    receive do
      {:listening, port} -> "localhost:#{port}"
    end
  end

  defp accept(listener, handle) do
    {:ok, socket} = :gen_tcp.accept(listener)
    handle.(socket)
    accept(listener, handle)
  end
end
