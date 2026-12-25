defmodule Projecthub.ApplicationTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  require Logger

  setup do
    on_exit(fn ->
      LoggerBackends.remove(Sentry.LoggerBackend)
      :logger.remove_handler_filter(LoggerBackends, :only_errors)
    end)
  end

  test "a warning passes the error reporting without a notice" do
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

  test "nothing is reported while the service stops" do
    Projecthub.Application.report_errors()
    assert Sentry.LoggerBackend in :gen_event.which_handlers(LoggerBackends)

    assert Projecthub.Application.prep_stop(:state) == :state
    refute Sentry.LoggerBackend in :gen_event.which_handlers(LoggerBackends)
  end
end
