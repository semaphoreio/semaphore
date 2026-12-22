defmodule Zebra.Workers.JobDeletionPolicyWorker do
  require Logger

  alias Zebra.Models.Job
  alias Zebra.Models.RetentionDeletionCursor
  alias Zebra.Models.RetentionWatermark

  defstruct [
    # period of sleep between worker ticks when jobs are deleted
    :naptime,
    # longer period of sleep when there is nothing to delete
    :longnaptime,
    # limit for deletions per batch
    :limit
  ]

  # The stored cursor skips the dead index entries left by earlier batches. It
  # expires so jobs that ended up behind it (a rolled back claim) are swept up.
  @cursor_ttl_sec 3600

  def start_link do
    with {:ok, worker_config} <- fetch_config(),
         {:ok, worker} <- validate_and_build_worker(worker_config) do
      pid = spawn_link(fn -> loop(worker) end)
      Logger.info("JobDeletionPolicyWorker started with config: #{inspect(worker)}")
      {:ok, pid}
    else
      {:error, reason} ->
        Logger.error("Failed to start JobDeletionPolicyWorker: #{reason}")
        {:error, reason}
    end
  end

  def loop(worker) do
    {deleted_any?, worker} = step(worker)

    sleep_for =
      if deleted_any? do
        worker.naptime
      else
        worker.longnaptime || worker.naptime
      end

    Logger.debug("Sleeping for #{sleep_for}ms...")
    :timer.sleep(sleep_for)

    loop(worker)
  end

  def step(worker) do
    deleted_expired? = tick(worker)

    case Zebra.Retention.mode() do
      :watermark ->
        {deleted_by_watermark?, worker} = watermark_tick(worker)
        {deleted_expired? or deleted_by_watermark?, worker}

      :mark ->
        {deleted_expired?, worker}
    end
  end

  def watermark_tick(worker) do
    deleted_any? =
      RetentionWatermark.effective()
      |> Enum.map(fn {org_id, cutoff_date} -> delete_before(worker, org_id, cutoff_date) end)
      |> Enum.any?()

    {deleted_any?, worker}
  end

  defp delete_before(worker, org_id, cutoff_date) do
    stored = RetentionDeletionCursor.get(org_id)
    sweep? = expired?(stored)
    cursor = if sweep?, do: nil, else: cursor_value(stored)

    case rescue_db_error(fn ->
           Job.claim_and_delete_jobs_before(org_id, cutoff_date, worker.limit, cursor)
         end) do
      {:ok, _deleted_stop_requests, 0, _cursor} ->
        if sweep?, do: RetentionDeletionCursor.touch(org_id)
        false

      {:ok, _deleted_stop_requests, deleted_jobs, next_cursor} ->
        Watchman.submit({"retention.deleted", []}, deleted_jobs, :count)
        Logger.info("Deleted #{deleted_jobs} jobs older than #{cutoff_date} for org #{org_id}.")

        RetentionDeletionCursor.advance(org_id, next_cursor)

        if sweep? and sweep_done?(deleted_jobs, worker.limit, next_cursor, stored),
          do: RetentionDeletionCursor.touch(org_id)

        true

      {:error, reason} ->
        Logger.error("Watermark cleanup failed for org #{org_id}: #{inspect(reason)}")
        if sweep?, do: RetentionDeletionCursor.touch(org_id)
        false
    end
  end

  defp expired?(nil), do: false

  defp expired?({_cursor, set_at}),
    do: DateTime.diff(DateTime.utc_now(), set_at) >= @cursor_ttl_sec

  defp cursor_value(nil), do: nil
  defp cursor_value({cursor, _set_at}), do: cursor

  defp sweep_done?(deleted_jobs, limit, next_cursor, {stored_cursor, _set_at}),
    do: deleted_jobs < limit or not before?(next_cursor, stored_cursor)

  defp before?({created_at, id}, {other_created_at, other_id}) do
    case DateTime.compare(created_at, other_created_at) do
      :lt -> true
      :gt -> false
      :eq -> id < other_id
    end
  end

  # A query timeout raises. Unrescued it kills the loop and the batch is retried
  # from a cold start.
  defp rescue_db_error(fun) do
    fun.()
  rescue
    e in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, e}
  end

  def tick(worker) do
    Logger.info("Starting cleanup tick (limit: #{worker.limit})...")

    case rescue_db_error(fn -> Job.claim_and_delete_expired_jobs(worker.limit) end) do
      {:ok, 0, 0} ->
        Logger.info("No expired jobs found for deletion.")
        false

      {:ok, deleted_stop_requests, deleted_jobs} ->
        total_deleted = deleted_stop_requests + deleted_jobs

        Watchman.submit({"retention.deleted", []}, deleted_jobs, :count)

        Logger.info(
          "Cleanup complete: deleted #{deleted_stop_requests} job stop requests and #{deleted_jobs} jobs (total: #{total_deleted})."
        )

        true

      {:error, reason} ->
        Logger.error("Cleanup tick failed: #{inspect(reason)}")
        false
    end
  end

  defp fetch_config do
    case Application.fetch_env(:zebra, __MODULE__) do
      {:ok, config} -> {:ok, config}
      :error -> {:error, "Worker configuration is missing"}
    end
  end

  defp validate_and_build_worker(config) do
    with {:ok, naptime} <- validate_naptime(config),
         {:ok, longnaptime} <- validate_longnaptime(config),
         {:ok, limit} <- validate_limit(config) do
      worker = %__MODULE__{
        naptime: naptime,
        longnaptime: longnaptime,
        limit: limit
      }

      {:ok, worker}
    end
  end

  defp validate_naptime(config) do
    case Keyword.fetch(config, :naptime) do
      {:ok, naptime} when is_integer(naptime) and naptime > 0 ->
        {:ok, naptime}

      {:ok, invalid} ->
        {:error, "Invalid naptime: expected positive integer, got #{inspect(invalid)}"}

      :error ->
        {:error, "naptime configuration is missing"}
    end
  end

  defp validate_longnaptime(config) do
    case Keyword.fetch(config, :longnaptime) do
      {:ok, longnaptime} when is_integer(longnaptime) and longnaptime > 0 ->
        {:ok, longnaptime}

      {:ok, nil} ->
        {:ok, nil}

      {:ok, invalid} ->
        {:error, "Invalid longnaptime: expected positive integer or nil, got #{inspect(invalid)}"}

      :error ->
        {:ok, nil}
    end
  end

  defp validate_limit(config) do
    case Keyword.fetch(config, :batch_size) do
      {:ok, limit} when is_integer(limit) and limit > 0 ->
        {:ok, limit}

      {:ok, invalid} ->
        {:error, "Invalid limit: expected positive integer, got #{inspect(invalid)}"}

      :error ->
        {:error, "limit configuration is missing"}
    end
  end
end
