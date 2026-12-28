defmodule Front.ApplicationTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  require Logger

  test "the web server starts last, so it stops before everything that a request needs" do
    # A supervisor lists what it started last first, and stops it first.
    [{first_to_stop, _pid, _type, _modules} | others] =
      Supervisor.which_children(Front.Supervisor)

    assert first_to_stop == FrontWeb.Endpoint

    for child <- [Front.TaskSupervisor, Front.Tracing.Store, :feature_provider_cache, :auth_cache],
        do: assert(List.keymember?(others, child, 0))
  end

  describe "error reports" do
    setup do
      on_exit(fn ->
        LoggerBackends.remove(Sentry.LoggerBackend)
        :logger.remove_handler_filter(LoggerBackends, :only_errors)
      end)
    end

    test "a warning passes them without a notice" do
      printed =
        capture_io(:stderr, fn ->
          Front.Application.report_errors()
          Logger.warning("a warning")
          Logger.flush()
          # The answer comes after the backend is done with the warning
          assert Sentry.LoggerBackend in :gen_event.which_handlers(LoggerBackends)
        end)

      assert printed == ""
    end

    test "nothing is reported while the application stops" do
      Front.Application.report_errors()
      assert Sentry.LoggerBackend in :gen_event.which_handlers(LoggerBackends)

      assert Front.Application.prep_stop(:state) == :state
      refute Sentry.LoggerBackend in :gen_event.which_handlers(LoggerBackends)
    end
  end
end
