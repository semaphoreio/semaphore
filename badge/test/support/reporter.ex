defmodule Support.Reporter do
  @moduledoc """
  Local stand-in for the error reporter: keeps every report it is sent.
  """

  use Plug.Router

  plug(:match)
  plug(:dispatch)

  post "/api/1/store" do
    {:ok, body, conn} = read_body(conn, length: 1_000_000)
    send(Application.fetch_env!(:badges, :report_to), {:report, decode(body)})

    conn |> put_resp_content_type("application/json") |> send_resp(200, ~s({"id": "1"}))
  end

  def server, do: {Plug.Cowboy, scheme: :http, plug: __MODULE__, options: [port: 0]}

  def enable do
    port = :ranch.get_port(__MODULE__.HTTP)

    Application.put_env(:badges, :report_to, self())
    Application.put_env(:sentry, :dsn, "http://public:secret@127.0.0.1:#{port}/1")
    Application.put_env(:sentry, :included_environments, [:test])

    :ok
  end

  def disable do
    Application.put_env(:sentry, :dsn, nil)
    Application.put_env(:sentry, :included_environments, [:prod])
  end

  def await(match?) do
    receive do
      {:report, report} -> if match?.(report), do: report, else: await(match?)
    after
      5_000 -> ExUnit.Assertions.flunk("no such error was reported")
    end
  end

  defp decode(body) do
    case Jason.decode(body) do
      {:ok, report} -> report
      _ -> body |> Base.decode64!() |> :zlib.uncompress() |> Jason.decode!()
    end
  end
end
