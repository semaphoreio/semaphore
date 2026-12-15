defmodule PipelinesAPI.Logs.DeadlineTest do
  use ExUnit.Case
  import ExUnit.CaptureLog

  alias PipelinesAPI.Logs.Deadline

  # A 100ms loghub deadline makes the response deadline 1.1s. A Plug.Test
  # conn has no cowboy connection, so the deadline kills the request process.
  setup do
    previous = Application.get_env(:pipelines_api, :loghub_stream_timeout)
    Application.put_env(:pipelines_api, :loghub_stream_timeout, 100)
    on_exit(fn -> Application.put_env(:pipelines_api, :loghub_stream_timeout, previous) end)
  end

  defp conn, do: Plug.Test.conn(:get, "/logs/job")

  # Runs `fun` under the deadline in its own process; returns how it ended.
  defp run_in_request(fun) do
    test = self()

    {pid, ref} =
      spawn_monitor(fn ->
        send(test, {:result, Deadline.run(conn(), "job", fun)})
      end)

    receive do
      {:DOWN, ^ref, :process, ^pid, reason} ->
        receive do
          {:result, result} -> {:returned, result}
        after
          0 -> {:killed, reason}
        end
    after
      5_000 -> flunk("the request process neither returned nor was killed")
    end
  end

  test "a request still running at the deadline is killed, logged and counted" do
    log =
      capture_log(fn ->
        assert {:killed, :killed} = run_in_request(fn _stop -> Process.sleep(3_000) end)
      end)

    assert log =~ "Log stream for job cut at the 1100ms response deadline"
  end

  test "a request that finishes in time returns, and the deadline never fires later" do
    log =
      capture_log(fn ->
        assert {:returned, :done} = run_in_request(fn _stop -> :done end)
        Process.sleep(1_500)
      end)

    refute log =~ "response deadline"
  end

  test "a request that stops the deadline is not cut, even past it" do
    log =
      capture_log(fn ->
        assert {:returned, :sent} =
                 run_in_request(fn stop ->
                   stop.()
                   stop.()
                   Process.sleep(1_500)
                   :sent
                 end)
      end)

    refute log =~ "response deadline"
  end

  test "the watchdog goes away with a request that is killed by someone else" do
    test = self()

    pid =
      spawn(fn ->
        Deadline.run(conn(), "job", fn _stop ->
          send(test, :running)
          Process.sleep(:infinity)
        end)
      end)

    assert_receive :running

    log =
      capture_log(fn ->
        Process.exit(pid, :kill)
        Process.sleep(1_500)
      end)

    refute log =~ "response deadline"
  end
end
