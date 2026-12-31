defmodule Audit.Retention.Deleter do
  @moduledoc """
  Periodic worker that deletes audit events whose `expires_at` has passed.

  Uses an adaptive cadence (mirroring Zebra's `JobDeletionPolicyWorker`): when a
  tick deletes a full batch there is likely more to clear, so the next tick is
  scheduled after the short `drain` interval; once a tick deletes less than a
  full batch the table is drained and the worker falls back to the longer `idle`
  interval. This lets it clear a backlog (e.g. the initial 400-day sweep)
  instead of being capped at `batch_size / idle_interval` rows per second.

  ## What is kept

  Before deleting, the `:audit_logs_retention` feature of each organization in a
  batch is checked again, and so is the retention floor (`Audit.Retention.floor/0`).
  An organization with a stream (in `streamers`, whatever its status) keeps its
  events until they are exported. Kept events are unmarked instead of deleted, so
  they leave the queue: turning the feature off stops deletion as soon as the
  feature change event arrives, and raising the floor keeps events marked under
  the old one. The next policy event marks them again with a new grace period if
  they are still due.

  ## Deletion record

  Each delete writes, in the same transaction, one row per organization to
  `retention_deletions` (`Audit.Retention.Deletion`): how many of its events were
  deleted, and the oldest and newest of their timestamps. Ticks that follow each
  other while a backlog drains form one run and add to that run's rows; the run
  ends when the worker goes idle, or when it restarts.

  ## Configuration

  Via application config (typically set from env vars in runtime.exs):

      config :audit, Audit.Retention.Deleter,
        enabled: true,
        batch_size: 100,
        sleep_period_sec: 30,
        drain_period_sec: 1

  ## Environment Variables

  - `RETENTION_DELETER_ENABLED` - "true" to enable (default: "false")
  - `RETENTION_DELETER_BATCH_SIZE` - max events per tick (default: "100")
  - `RETENTION_DELETER_SLEEP_PERIOD_SEC` - idle interval, seconds between ticks
    when nothing is left to delete (default: "30")
  - `RETENTION_DELETER_DRAIN_PERIOD_SEC` - drain interval, seconds between ticks
    while a backlog is being cleared (default: "1")
  """

  use GenServer

  require Logger

  alias Audit.Retention
  alias Audit.Retention.Queries

  @default_batch_size 100
  @default_idle_period_sec 30
  @default_drain_period_sec 1
  @min_batch_size 1
  @min_period_sec 1
  @backlog_submission_every_ticks 20

  def start_link(_opts \\ []) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  @impl true
  def init([]) do
    config = load_config()

    Logger.info(
      "[Retention] Deleter started batch_size=#{config.batch_size} idle_ms=#{config.idle_interval_ms} drain_ms=#{config.drain_interval_ms}"
    )

    schedule(config.idle_interval_ms)
    {:ok, config}
  end

  @impl true
  def handle_info(:tick, state) do
    run_id = state.run_id || Ecto.UUID.generate()
    processed = delete_batch(state.batch_size, run_id)
    state = maybe_submit_backlog(state)

    # A full batch means the table likely still holds expired rows, so keep
    # draining quickly in the same run; anything less ends the run.
    if processed >= state.batch_size do
      schedule(state.drain_interval_ms)
      {:noreply, %{state | run_id: run_id}}
    else
      schedule(state.idle_interval_ms)
      {:noreply, %{state | run_id: nil}}
    end
  end

  defp delete_batch(batch_size, run_id) do
    case Queries.delete_expired_batch(
           batch_size,
           &Retention.enabled?/1,
           Retention.floor(),
           run_id
         ) do
      {:ok, %{deleted: deleted, unmarked: unmarked}} ->
        report(deleted, unmarked, run_id)
        deleted + unmarked

      # The delete and its record were committed before the unmark failed.
      {:error, reason, %{deleted: deleted}} ->
        report(deleted, 0, run_id)
        report_error(reason)
        deleted

      {:error, reason} ->
        report_error(reason)
        0
    end
  end

  defp report(deleted, unmarked, run_id) do
    if deleted > 0 do
      Watchman.submit({"retention.deleted", []}, deleted, :count)
      Logger.info("[Retention] deleted=#{deleted} run=#{run_id}")
    end

    if unmarked > 0 do
      Watchman.submit({"retention.delete.unmarked", []}, unmarked, :count)

      Logger.info(
        "[Retention] unmarked=#{unmarked}: feature off, younger than the retention floor, or not exported yet"
      )
    end
  end

  defp report_error(reason) do
    Watchman.increment("retention.delete.error")
    Logger.error("[Retention] delete error: #{inspect(reason)}")
  end

  defp maybe_submit_backlog(state) do
    tick = state.backlog_tick + 1

    if rem(tick, @backlog_submission_every_ticks) == 0 do
      submit_backlog()
      %{state | backlog_tick: 0}
    else
      %{state | backlog_tick: tick}
    end
  end

  defp submit_backlog do
    case Queries.expired_count() do
      {:ok, count, capped?} ->
        Watchman.submit("retention.backlog", count, :gauge)
        if capped?, do: Watchman.increment("retention.backlog.cap_hit")

      {:error, reason} ->
        Watchman.increment("retention.backlog.error")
        Logger.error("[Retention] backlog metric query failed: #{inspect(reason)}")
    end
  end

  defp schedule(interval_ms) do
    Process.send_after(self(), :tick, interval_ms)
  end

  defp load_config do
    app_config = Application.get_env(:audit, __MODULE__, [])

    batch_size =
      validate_positive_integer(app_config, :batch_size, @default_batch_size, @min_batch_size)

    idle_sec =
      validate_positive_integer(
        app_config,
        :sleep_period_sec,
        @default_idle_period_sec,
        @min_period_sec
      )

    drain_sec =
      validate_positive_integer(
        app_config,
        :drain_period_sec,
        @default_drain_period_sec,
        @min_period_sec
      )

    %{
      batch_size: batch_size,
      idle_interval_ms: idle_sec * 1000,
      drain_interval_ms: drain_sec * 1000,
      backlog_tick: @backlog_submission_every_ticks - 1,
      run_id: nil
    }
  end

  defp validate_positive_integer(config, key, default, min_value) do
    value = Keyword.get(config, key, default)

    if is_integer(value) and value >= min_value do
      value
    else
      Logger.warning(
        "[Retention] invalid #{key}=#{inspect(value)} for #{inspect(__MODULE__)}, using #{default}"
      )

      default
    end
  end
end
