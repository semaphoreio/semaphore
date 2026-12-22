defmodule Support.Http do
  @moduledoc """
  Sends requests as raw bytes over TCP, so that a test sees exactly what a client
  or an image cache gets: the status line, every header and the body.
  """

  @org_id "a927b83f-051d-4d2b-ae93-91fc92862a2b"

  def org_id, do: @org_id

  def port, do: :ranch.get_port(Badges.Api.HTTP)

  def server, do: {Plug.Cowboy, scheme: :http, plug: Badges.Api, options: [port: 0]}

  def get(path, opts \\ []), do: request("GET", path, opts)

  def request(method, path, opts \\ []) do
    headers = Keyword.get(opts, :headers, ["x-semaphore-org-id: #{@org_id}"])
    head = ["#{method} ", path, " HTTP/1.1"]
    lines = [head, "host: badge.test"] ++ headers ++ ["connection: close", "", ""]

    lines |> Enum.intersperse("\r\n") |> send_raw(Keyword.get(opts, :timeout, 15_000))
  end

  def send_raw(data, timeout \\ 15_000) do
    {:ok, socket} = :gen_tcp.connect({127, 0, 0, 1}, port(), [:binary, active: false])
    :ok = :gen_tcp.send(socket, data)
    response = socket |> read("", timeout) |> parse()
    :gen_tcp.close(socket)

    response
  end

  defp read(socket, acc, timeout) do
    if complete?(acc) do
      acc
    else
      case :gen_tcp.recv(socket, 0, timeout) do
        {:ok, data} -> read(socket, acc <> data, timeout)
        {:error, :closed} -> acc
      end
    end
  end

  defp complete?(response) do
    with [head, body] <- String.split(response, "\r\n\r\n", parts: 2),
         [_, length] <- Regex.run(~r/\r\ncontent-length: (\d+)/, head) do
      byte_size(body) >= String.to_integer(length)
    else
      _ -> false
    end
  end

  # The date is the only header that changes from one request to the next.
  defp parse(response) do
    [head, body] = String.split(response, "\r\n\r\n", parts: 2)
    [status_line | headers] = String.split(head, "\r\n")

    headers =
      headers
      |> Enum.map(&(&1 |> String.split(": ", parts: 2) |> List.to_tuple()))
      |> Enum.reject(fn {name, _} -> name == "date" end)
      |> Enum.sort()

    status = status_line |> String.split(" ") |> Enum.at(1) |> String.to_integer()

    %{status: status, headers: headers, body: body}
  end
end
