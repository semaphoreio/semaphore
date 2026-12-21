defmodule Ppl.Retention.Deleter.WorkerTest do
  use ExUnit.Case, async: false

  import Mock

  alias Ppl.Retention.Deleter.Worker
  alias Ppl.Retention.StateAgent

  setup do
    stop_if_running()
    start_supervised!(StateAgent)
    Worker.update_config(interval_ms: 60_000, batch_size: 10)
    Worker.resume()
    pid = start_supervised!(Worker)
    on_exit(fn -> stop_if_running() end)
    {:ok, pid: pid}
  end

  describe "pause/resume" do
    test "starts in running state" do
      assert Worker.status() == :running
      assert Worker.paused?() == false
    end

    test "pause sets status to paused" do
      :ok = Worker.pause()
      assert Worker.status() == :paused
      assert Worker.paused?() == true
    end

    test "resume sets status to running" do
      :ok = Worker.pause()
      :ok = Worker.resume()
      assert Worker.status() == :running
      assert Worker.paused?() == false
    end

    test "pause_for expires after duration" do
      :ok = Worker.pause_for(10)
      assert Worker.paused?() == true
      :timer.sleep(20)
      assert Worker.paused?() == false
    end
  end

  describe "config" do
    test "returns current configuration" do
      config = Worker.config()
      assert config.interval_ms == 60_000
      assert config.batch_size == 10
    end

    test "update_config changes configuration" do
      :ok = Worker.update_config(interval_ms: 5_000, batch_size: 50)
      config = Worker.config()
      assert config.interval_ms == 5_000
      assert config.batch_size == 50
    end

    test "update_config with partial options" do
      :ok = Worker.update_config(batch_size: 25)
      config = Worker.config()
      assert config.interval_ms == 60_000
      assert config.batch_size == 25
    end
  end

  defp stop_if_running do
    case Process.whereis(Worker) do
      nil -> :ok
      pid -> GenServer.stop(pid)
    end
  end

  describe "delete_before_watermarks/3" do
    test "mark mode never deletes by watermark" do
      with_mock Ppl.Retention.Watermarks, effective: fn -> [{"org", ~N[2025-06-01 12:00:00]}] end do
        assert Worker.delete_before_watermarks(:mark, 10, %{}) == %{}
        assert_not_called(Ppl.Retention.Watermarks.effective())
      end
    end

    test "watermark mode deletes before each effective cutoff and keeps the cursor" do
      cutoff = ~N[2025-06-01 12:00:00.000000]
      cursor = {~N[2025-05-01 10:00:00.000000], UUID.uuid4()}

      with_mocks [
        {Ppl.Retention.Watermarks, [], [effective: fn -> [{"org", cutoff}] end]},
        {Ppl.Retention.Deleter.Queries, [],
         [delete_before_cutoff: fn _org_id, _cutoff, _limit, _cursor -> {:ok, 3, cursor} end]}
      ] do
        cursors = Worker.delete_before_watermarks(:watermark, 10, %{})

        assert_called(Ppl.Retention.Deleter.Queries.delete_before_cutoff("org", cutoff, 10, nil))
        assert {^cursor, _set_at} = cursors["org"]

        Worker.delete_before_watermarks(:watermark, 10, cursors)

        assert_called(Ppl.Retention.Deleter.Queries.delete_before_cutoff("org", cutoff, 10, cursor))
      end
    end

    test "watermark mode keeps its cursors when a delete fails" do
      with_mocks [
        {Ppl.Retention.Watermarks, [], [effective: fn -> [{"org", ~N[2025-06-01 12:00:00]}] end]},
        {Ppl.Retention.Deleter.Queries, [],
         [delete_before_cutoff: fn _org_id, _cutoff, _limit, _cursor -> {:error, :boom} end]}
      ] do
        assert Worker.delete_before_watermarks(:watermark, 10, %{}) == %{}
      end
    end
  end
end
