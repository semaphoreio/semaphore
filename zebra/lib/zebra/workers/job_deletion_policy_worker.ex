defmodule Zebra.Workers.JobDeletionPolicyWorker do
  require Logger

  alias Zebra.Models.Job
  alias Zebra.Models.RetentionWatermark

  defstruct [
    # period of sleep between worker ticks when jobs are deleted
    :naptime,
    # longer period of sleep when there is nothing to delete
    :longnaptime,
    # limit for deletions per batch
    :limit,
    # watermark mode: organization id => {last deleted {created_at, id}, set at}
    cursors: %{}
  ]

  # A cursor skips the dead index entries left by earlier batches. It expires so
  # jobs that ended up behind it (a rolled back claim) are found again.
  @cursor_ttl_ms 3_600_000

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
    Enum.reduce(RetentionWatermark.effective(), {false, worker}, fn {org_id, cutoff_date},
                                                                    {deleted_any?, worker} ->
      cursor = fresh_cursor(worker.cursors[org_id])

      case Job.claim_and_delete_jobs_before(
             org_id,
             cutoff_date,
             worker.limit,
             cursor_value(cursor)
           ) do
        {:ok, _deleted_stop_requests, 0, _cursor} ->
          {deleted_any?, put_cursor(worker, org_id, cursor)}

        {:ok, _deleted_stop_requests, deleted_jobs, next_cursor} ->
          Watchman.submit({"retention.deleted", []}, deleted_jobs, :count)
          Logger.info("Deleted #{deleted_jobs} jobs older than #{cutoff_date} for org #{org_id}.")

          {true, put_cursor(worker, org_id, {next_cursor, cursor_set_at(cursor)})}

        {:error, reason} ->
          Logger.error("Watermark cleanup failed for org #{org_id}: #{inspect(reason)}")
          {deleted_any?, worker}
      end
    end)
  end

  defp fresh_cursor(cursor = {_, set_at}) do
    if System.monotonic_time(:millisecond) - set_at < @cursor_ttl_ms, do: cursor, else: nil
  end

  defp fresh_cursor(nil), do: nil

  defp cursor_value({value, _}), do: value
  defp cursor_value(nil), do: nil

  defp cursor_set_at({_, set_at}), do: set_at
  defp cursor_set_at(nil), do: System.monotonic_time(:millisecond)

  defp put_cursor(worker, org_id, nil),
    do: %{worker | cursors: Map.delete(worker.cursors, org_id)}

  defp put_cursor(worker, org_id, cursor),
    do: %{worker | cursors: Map.put(worker.cursors, org_id, cursor)}

  def tick(worker) do
    Logger.info("Starting cleanup tick (limit: #{worker.limit})...")

    case Job.claim_and_delete_expired_jobs(worker.limit) do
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
