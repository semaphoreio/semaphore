defmodule Support.HttpServer do
  @moduledoc """
  A web server for one test. It sends each request to the test process with the bytes as they
  arrived, `{:http_request, bytes}`, and answers with the next one of `answers`.
  """

  @ok "HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\nok"

  def start(answers \\ []) do
    test = self()
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    task = {Task, fn -> accept(listener, test, answers) end}
    server = ExUnit.Callbacks.start_supervised!(Supervisor.child_spec(task, id: port))
    :ok = :gen_tcp.controlling_process(listener, server)

    "http://127.0.0.1:#{port}"
  end

  defp accept(listener, test, answers) do
    {:ok, socket} = :gen_tcp.accept(listener)
    accept(listener, test, serve(socket, test, answers))
  end

  defp serve(socket, test, answers) do
    case read(socket, "") do
      {:ok, request} ->
        send(test, {:http_request, request})
        {answer, answers} = List.pop_at(answers, 0, @ok)
        if answer != :silence, do: :gen_tcp.send(socket, answer)
        serve(socket, test, answers)

      {:error, _reason} ->
        answers
    end
  end

  defp read(socket, bytes) do
    with [head, body] <- String.split(bytes, "\r\n\r\n", parts: 2),
         [_, length] <- Regex.run(~r/content-length: (\d+)/i, head),
         true <- byte_size(body) >= String.to_integer(length) do
      {:ok, bytes}
    else
      _ -> with {:ok, more} <- :gen_tcp.recv(socket, 0), do: read(socket, bytes <> more)
    end
  end
end
