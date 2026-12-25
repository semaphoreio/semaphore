defmodule Projecthub.ApplicationTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  require Logger

  test "a warning passes the error reporting without a notice" do
    on_exit(fn -> LoggerBackends.remove(Sentry.LoggerBackend) end)

    printed =
      capture_io(:stderr, fn ->
        Projecthub.Application.report_errors()
        Logger.warning("a warning")
        Logger.flush()
        # The answer comes after the backend is done with the warning
        assert Sentry.LoggerBackend in :gen_event.which_handlers(LoggerBackends)
      end)

    assert printed == ""
  end
end
