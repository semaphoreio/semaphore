defmodule Badges.ErrorReportTest do
  @moduledoc """
  Errors reach the error reporter, with the request they happened in.
  """

  use ExUnit.Case

  import ExUnit.CaptureLog

  alias Support.{Http, Reporter}

  setup_all do
    start_supervised!(Http.server())
    start_supervised!(Reporter.server())

    :ok
  end

  setup do
    Reporter.enable()
    on_exit(&Reporter.disable/0)
  end

  test "error raised in a request is reported with the request" do
    capture_log(fn ->
      Http.get("/badges/testproject.svg?style=shields", headers: ["x-request-id: 1"])

      report = Reporter.await(fn report -> report["request"]["url"] end)

      assert [%{"type" => "ArgumentError", "value" => value}] = report["exception"]
      assert report["message"] == "(ArgumentError) #{String.trim_trailing(value)}"
      assert report["level"] == "error"
      assert report["environment"] == "test"
      assert report["culprit"] =~ "/1"

      assert %{
               "url" => "http://badge.test:80/badges/testproject.svg",
               "method" => "GET",
               "query_string" => "style=shields",
               "headers" => %{"host" => "badge.test", "x-request-id" => "1"},
               "env" => %{"SERVER_NAME" => "badge.test", "REMOTE_ADDR" => "127.0.0.1"}
             } = report["request"]

      assert "Badges.Api.render_badge/3" in functions(report)
    end)
  end

  test "crash of a process is reported" do
    capture_log(fn ->
      spawn(fn -> raise "crash in a process" end)

      report = Reporter.await(fn report -> report["message"] =~ "crash in a process" end)

      assert [%{"type" => "RuntimeError", "value" => "crash in a process"}] = report["exception"]
      assert report["level"] == "error"
      assert report["request"] == %{}
    end)
  end

  defp functions(report), do: Enum.map(report["stacktrace"]["frames"], & &1["function"])
end
