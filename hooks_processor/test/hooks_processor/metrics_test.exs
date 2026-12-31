defmodule MetricsTest do
  use ExUnit.Case, async: false

  alias HooksProcessor.Metrics
  alias HooksProcessor.Hooks.Model.HooksQueries

  setup_all do
    Application.stop(:watchman)

    Test.Helpers.wait_until_stopped(:watchman)

    on_exit(fn ->
      Test.Helpers.ensure_unregistered(Watchman.Server)
      Application.ensure_all_started(:watchman)
    end)
  end

  setup do
    Test.Helpers.ensure_unregistered(Watchman.Server)

    Process.register(self(), Watchman.Server)
    Test.Helpers.truncate_db()

    :ok
  end

  test "it can start" do
    children = [Metrics]

    opts = [strategy: :one_for_one]
    assert {:ok, pid} = Supervisor.start_link(children, opts)

    Process.unlink(pid)
    Process.exit(pid, :kill)
  end

  describe "measuring stuck hooks" do
    test "when there are no stuck hooks" do
      assert {:ok, _} = create_hook(%{state: "launching"})

      Metrics.measure()

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.stuck.count", ["total"]},
                          external: {"IncomingHooks.processing", [state: "stuck"]}
                        ], 0, :gauge}}
    end

    test "when there are several stuck hooks" do
      assert {:ok, _} = create_hook(%{inserted_at: ago(10, :mins)})
      assert {:ok, _} = create_hook(%{inserted_at: ago(3, :hours)})

      Metrics.measure()

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.stuck.count", ["total"]},
                          external: {"IncomingHooks.processing", [state: "stuck"]}
                        ], 2, :gauge}}
    end

    test "when there are several stuck hooks but are over the deadline" do
      assert {:ok, _} = create_hook(%{inserted_at: ago(10, :days)})
      assert {:ok, _} = create_hook(%{inserted_at: ago(3, :days)})

      Metrics.measure()

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.stuck.count", ["total"]},
                          external: {"IncomingHooks.processing", [state: "stuck"]}
                        ], 0, :gauge}}
    end
  end

  describe "counting without a cap" do
    test "reports every stuck hook, past the 100 rows the resurrector loads" do
      Enum.each(1..120, fn _ -> assert {:ok, _} = create_hook(%{inserted_at: ago(10, :mins)}) end)

      Metrics.measure()

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.stuck.count", ["total"]},
                          external: {"IncomingHooks.processing", [state: "stuck"]}
                        ], 120, :gauge}}
    end
  end

  describe "hooks waiting on GitHub mergeability" do
    test "are reported as waiting, not as stuck, while within the retry budget" do
      assert {:ok, _} = create_hook(%{inserted_at: ago(10, :mins)}, "waiting_mergeable")
      assert {:ok, _} = create_hook(%{inserted_at: ago(30, :mins)}, "waiting_mergeable")
      assert {:ok, _} = create_hook(%{inserted_at: ago(10, :mins)})

      Metrics.measure()

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.stuck.count", ["total"]},
                          external: {"IncomingHooks.processing", [state: "stuck"]}
                        ], 1, :gauge}}

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.waiting_mergeable", ["total"]},
                          external: {"IncomingHooks.processing", [state: "waiting_mergeable"]}
                        ], 2, :gauge}}
    end

    test "are reported as stuck once past the retry budget" do
      assert {:ok, _} = create_hook(%{inserted_at: ago(2, :hours)}, "waiting_mergeable")
      assert {:ok, _} = create_hook(%{inserted_at: ago(5, :mins)}, "waiting_mergeable")

      Metrics.measure()

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.stuck.count", ["total"]},
                          external: {"IncomingHooks.processing", [state: "stuck"]}
                        ], 1, :gauge}}

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.waiting_mergeable", ["total"]},
                          external: {"IncomingHooks.processing", [state: "waiting_mergeable"]}
                        ], 1, :gauge}}
    end

    test "are reported as zero when no hook waits" do
      assert {:ok, _} = create_hook(%{inserted_at: ago(10, :mins)})

      Metrics.measure()

      assert_received {:"$gen_cast",
                       {:send,
                        [
                          internal: {"hooks.processing.waiting_mergeable", ["total"]},
                          external: {"IncomingHooks.processing", [state: "waiting_mergeable"]}
                        ], 0, :gauge}}
    end
  end

  defp create_hook(params, state) do
    {:ok, hook} = create_hook(params)
    HooksQueries.update_webhook(hook, %{}, state)
  end

  defp create_hook(params) do
    defaults = %{
      project_id: UUID.uuid4(),
      organization_id: UUID.uuid4(),
      provider: "github",
      repository_id: UUID.uuid4(),
      received_at: DateTime.utc_now(),
      inserted_at: DateTime.utc_now(),
      webhook: %{"id" => "lol"},
      state: "processing"
    }

    params = Map.merge(defaults, params)

    HooksQueries.insert(params)
  end

  defp now, do: DateTime.utc_now()

  defp ago(n, :secs), do: DateTime.add(now(), -n, :second)
  defp ago(n, :mins), do: ago(n * 60, :secs)
  defp ago(n, :hours), do: ago(n * 60, :mins)
  defp ago(n, :days), do: ago(n * 24, :hours)
end
