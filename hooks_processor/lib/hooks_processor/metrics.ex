defmodule HooksProcessor.Metrics do
  @moduledoc """
  Sends hook related metrics to statsd every
  N minutes. The metrics that we send are:

    - hooks.processing.stuck.count
    - hooks.processing.waiting_mergeable

  The counts cover the whole DB, so run this in one pod only (START_METRICS).
  """

  alias HooksProcessor.Hooks.Model.HooksQueries
  alias LogTee, as: LT

  # in milis
  @naptime 60 * 1000
  @treshold 15 * 1000

  # in seconds
  @deadline 24 * 60 * 60
  # A hook waiting on GitHub mergeability is rescheduled every 2 minutes, 10
  # times by default. Past this age the retries are gone, so it counts as stuck.
  @waiting_overdue 45 * 60

  @provider "github"

  def child_spec(_) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, []}
    }
  end

  def start_link do
    pid = spawn_link(fn -> loop() end)

    {:ok, pid}
  end

  def loop do
    :timer.sleep(@naptime)

    LT.info("", "Started measuring stuck hooks")

    measure()
    loop()
  end

  def measure do
    measure_stuck()
    measure_waiting_mergeable()
  end

  defp measure_stuck do
    {:ok, count} = HooksQueries.count_hooks_stuck_in_processing(@provider, @treshold, @deadline, @waiting_overdue)

    Watchman.submit(
      [internal: {"hooks.processing.stuck.count", ["total"]}, external: {"IncomingHooks.processing", [state: "stuck"]}],
      count
    )
  rescue
    e ->
      LT.warn(e, "Failed to count stuck hooks")
  end

  defp measure_waiting_mergeable do
    {:ok, count} = HooksQueries.count_hooks_waiting_mergeable(@provider, @waiting_overdue)

    Watchman.submit(
      [
        internal: {"hooks.processing.waiting_mergeable", ["total"]},
        external: {"IncomingHooks.processing", [state: "waiting_mergeable"]}
      ],
      count
    )
  rescue
    e ->
      LT.warn(e, "Failed to count hooks waiting on mergeability")
  end
end
