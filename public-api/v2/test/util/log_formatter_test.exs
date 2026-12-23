defmodule PublicAPI.Util.LogFormatterTest do
  use ExUnit.Case

  @report "type.googleapis.com/google.devtools.clouderrorreporting.v1beta1.ReportedErrorEvent"

  defmodule Handler do
    @moduledoc false
    def log(event, %{config: test}) do
      send(test, {:line, event |> PublicAPI.Util.LogFormatter.format([]) |> Jason.decode!()})
    end
  end

  defmodule CrashingPlug do
    @moduledoc false
    def init(opts), do: opts
    def call(_conn, _opts), do: raise("in the request")
  end

  setup do
    :ok = :logger.add_handler(__MODULE__, Handler, %{config: self()})
    on_exit(fn -> :logger.remove_handler(__MODULE__) end)
  end

  test "a request that crashes gives an error report with the request" do
    port = 4998
    start_supervised!({Plug.Cowboy, scheme: :http, plug: CrashingPlug, options: [port: port]})
    assert {:ok, %{status_code: 500}} = HTTPoison.get("http://localhost:#{port}/path")

    line = error_line()
    assert %{"@type" => @report, "severity" => "ERROR", "message" => "in the request"} = line
    assert line["stack_trace"] =~ "** (RuntimeError) in the request\n"
    assert line["stack_trace"] =~ "log_formatter_test.exs"
    assert %{"service" => _} = line["serviceContext"]
    assert %{"requestUrl" => "http://localhost:4998/path"} = line["httpRequest"]
    assert %{"httpRequest" => %{"requestMethod" => "GET"}} = line["context"]
  end

  test "a process that crashes gives an error report" do
    Task.start(fn -> raise "in the task" end)
    line = error_line()
    assert %{"@type" => @report, "message" => "in the task", "serviceContext" => _} = line
    assert line["stack_trace"] =~ "** (RuntimeError) in the task\n"

    {:ok, agent} = Agent.start(fn -> 1 end)
    Agent.cast(agent, fn _ -> raise "in the server" end)
    assert %{"@type" => @report, "message" => "in the server"} = error_line()
  end

  test "text stays text" do
    require Logger
    Logger.error("no crash")
    line = error_line()
    assert line["message"] == "no crash"
    refute Map.has_key?(line, "@type")
  end

  defp error_line do
    assert_receive {:line, %{"severity" => "ERROR"} = line}, 2_000
    line
  end
end
