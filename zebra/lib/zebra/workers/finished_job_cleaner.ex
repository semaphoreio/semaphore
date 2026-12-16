defmodule Zebra.Workers.FinishedJobCleaner do
  @moduledoc """
  Drops data that finished jobs no longer need, once they are older than a
  cutoff. Runs in one of two modes, each with its own cursor, cutoff,
  throttling and start flag:

  :credentials (this module, 3 days by default)
    - agent_auth_token: still needed by post-job processing for a while
      after the job finishes, so it is not cleared at finish.
    - private_ssh_key: already cleared when the job finishes; cleared here
      too for rows written before that.

  :request (Zebra.Workers.FinishedJobRequestTrimmer, 3 days by default)
    - request: reduced to its SEMAPHORE_GIT_* env vars, the only part still
      read once the job is finished (see JobRequest.finished_payload/1).

  The worker walks jobs in (finished_at, id) order, which is served by the
  jobs (finished_at, id) index, one batch per tick. Progress is stored in
  job_cleanup_cursors, so a restarted worker resumes where it stopped.

  The cursor is created on the first tick at the cutoff of that moment, so
  the worker only handles jobs that pass the cutoff from then on. Jobs that
  were already past it are left alone (they are cleaned once, by hand, up
  to the cursor's starting point). Every update is guarded by the
  same predicates, so processing a row twice changes nothing.

  Rows locked by another transaction (for example the retention workers) are
  not waited on: the batch is cut short before the first locked row and the
  cursor stops there, so the row is visited again on the next tick.

  Throttling: at most `batch_size` rows per tick, `naptime` ms between ticks
  while there is work, `longnaptime` ms once it has caught up with the cutoff.

  Metrics (prefixed with the mode's metric name): scanned and lock_skipped
  rows per tick, cleaned (credentials) or trimmed, trim_skipped and trim_gone
  (request), locked ticks (another replica holds the cursor), failed ticks
  (tick.failed) and cursor_lag_seconds, how far the cursor is behind the
  cutoff (0 once caught up).
  """

  require Logger
  import Ecto.Query

  alias Zebra.LegacyRepo, as: Repo
  alias Zebra.Models.Job
  alias Zebra.Apis.PublicJobApi.Serializer
  alias Zebra.Workers.JobRequestFactory.JobRequest

  # A new name starts a new cursor (at the cutoff, see ensure_cursor/2).
  @cursor_names %{
    credentials: "finished_job_cleaner",
    request: "finished_job_request_trimmer"
  }
  @metric_names %{
    credentials: "finished_job_cleaner",
    request: "finished_job_request_trimmer"
  }
  # first_start: :beginning starts a new cursor at the oldest job instead
  # of at the cutoff (tests, or a deliberate full pass)
  @beginning ~N[1970-01-01 00:00:00]
  @start_job_id "00000000-0000-0000-0000-000000000000"

  # copies up to this far ahead of the cursor are trimmed at copy time, see
  # copy_request/1
  @copy_margin_seconds 3_600

  defstruct [
    :mode,
    :cursor_name,
    :cutoff_days,
    :batch_size,
    :naptime,
    :longnaptime,
    :first_start
  ]

  def start_link, do: start_link(__MODULE__, :credentials)

  @doc """
  Starts the worker in `mode`, configured by the application env under
  `config_key`.
  """
  def start_link(config_key, mode) do
    with {:ok, config} <- fetch_config(config_key),
         {:ok, worker} <- build(Keyword.put(config, :mode, mode)) do
      pid = spawn_link(fn -> loop(worker) end)
      Logger.info("#{inspect(config_key)} started with config: #{inspect(worker)}")
      {:ok, pid}
    else
      {:error, reason} ->
        Logger.error("Failed to start #{inspect(config_key)}: #{reason}")
        {:error, reason}
    end
  end

  def loop(worker) do
    result = tick(worker)

    :timer.sleep(naptime(worker, result))

    loop(worker)
  end

  @doc """
  Sleep before the next tick: short while full batches keep coming, long once
  the walk has reached the cutoff or the tick could not run.
  """
  def naptime(worker, {:ok, %{scanned: scanned}}) when scanned >= worker.batch_size,
    do: worker.naptime

  # a locked row cut the batch short: retry soon, the lock is usually brief
  def naptime(worker, {:ok, %{lock_skipped: skipped}}) when skipped > 0,
    do: worker.naptime

  def naptime(worker, _), do: worker.longnaptime

  @doc """
  Processes one batch. Returns {:ok, stats}, or {:ok, :locked} when another
  instance holds the cursor. stats has scanned, lock_skipped and
  cursor_lag_seconds, plus cleaned (:credentials) or trimmed, trim_skipped
  and trim_gone (:request).
  """
  def tick(worker) do
    metric = @metric_names[worker.mode]

    Watchman.benchmark("#{metric}.tick.duration", fn ->
      Repo.transaction(fn -> process_batch(worker) end)
    end)
    |> case do
      {:ok, {:ok, stats}} ->
        submit_metrics(metric, stats)
        {:ok, stats}

      {:ok, :locked} ->
        Watchman.increment("#{metric}.locked")
        {:ok, :locked}

      {:error, reason} ->
        tick_failed(metric, "tick failed: #{inspect(reason)}")
        {:error, reason}
    end
  rescue
    e ->
      tick_failed(@metric_names[worker.mode], "tick raised: #{inspect(e)}")
      {:error, e}
  end

  # A failed tick submits no stats, so cursor_lag_seconds would only go
  # stale. Count the failure so it can be alerted on.
  defp tick_failed(metric, message) do
    Logger.error("#{metric} #{message}")
    Watchman.increment("#{metric}.tick.failed")
  end

  defp process_batch(worker) do
    cutoff = cutoff(worker)
    ensure_cursor(worker, cutoff)

    case lock_cursor(worker.cursor_name) do
      nil ->
        :locked

      {cursor_finished_at, cursor_id} ->
        batch = next_batch(cursor_finished_at, cursor_id, cutoff, worker.batch_size)

        {processed, lock_skipped} = claim(batch)
        done = process(worker.mode, processed)

        cursor =
          case List.last(processed) do
            nil ->
              {cursor_finished_at, cursor_id}

            {finished_at, id} ->
              move_cursor(worker.cursor_name, finished_at, id)
              {finished_at, id}
          end

        caught_up? = length(batch) < worker.batch_size and lock_skipped == 0

        {:ok,
         Map.merge(done, %{
           scanned: length(processed),
           lock_skipped: lock_skipped,
           cursor_lag_seconds: cursor_lag(cursor, cutoff, caught_up?)
         })}
    end
  end

  # Locks the batch rows without waiting (SKIP LOCKED). The batch is cut
  # before the first row that could not be locked (held by another
  # transaction, or deleted since it was read), so the cursor never moves past
  # a row that was not processed. Returns {processed rows, skipped rows}.
  defp claim([]), do: {[], 0}

  defp claim(batch) do
    ids = Enum.map(batch, fn {_, id} -> id end)

    locked =
      from(j in Job,
        where: j.id in ^ids,
        lock: "FOR UPDATE SKIP LOCKED",
        select: j.id
      )
      |> Repo.all()
      |> MapSet.new()

    processed = Enum.take_while(batch, fn {_, id} -> MapSet.member?(locked, id) end)

    {processed, length(batch) - length(processed)}
  end

  defp cursor_lag(_cursor, _cutoff, true), do: 0

  defp cursor_lag({cursor_finished_at, _}, cutoff, false) do
    max(NaiveDateTime.diff(DateTime.to_naive(cutoff), to_naive(cursor_finished_at)), 0)
  end

  defp cutoff(worker) do
    DateTime.utc_now()
    |> DateTime.add(-worker.cutoff_days * 86_400, :second)
    |> DateTime.truncate(:second)
  end

  defp next_batch(cursor_finished_at, cursor_id, cutoff, limit) do
    from(j in Job,
      where: j.finished_at < ^cutoff,
      where:
        fragment(
          "(?, ?) > (?, ?)",
          j.finished_at,
          j.id,
          ^cursor_finished_at,
          type(^cursor_id, :binary_id)
        ),
      order_by: [asc: j.finished_at, asc: j.id],
      limit: ^limit,
      # raw value: the :utc_datetime field type would drop microseconds, and a
      # cursor rounded down could keep selecting the same rows
      select: {fragment("?", j.finished_at), j.id}
    )
    |> Repo.all()
  end

  defp process(:credentials, processed), do: %{cleaned: clean(processed)}
  defp process(:request, processed), do: trim_requests(processed)

  defp clean([]), do: 0

  defp clean(batch) do
    ids = Enum.map(batch, fn {_, id} -> id end)

    {cleaned, _} =
      from(j in Job,
        where: j.id in ^ids,
        where: j.aasm_state == ^Job.state_finished(),
        where: not is_nil(j.agent_auth_token) or not is_nil(j.private_ssh_key)
      )
      |> Repo.update_all(set: [agent_auth_token: nil, private_ssh_key: nil])

    cleaned
  end

  defp trim_requests([]), do: %{trimmed: 0, trim_skipped: 0, trim_gone: 0}

  defp trim_requests(batch) do
    ids = Enum.map(batch, fn {_, id} -> id end)

    results =
      from(j in Job,
        where: j.id in ^ids,
        where: j.aasm_state == ^Job.state_finished(),
        where: not is_nil(j.request),
        select: {j.id, j.request}
      )
      |> Repo.all()
      |> Enum.map(fn {id, request} -> {id, trim(request)} end)

    to_write = for {id, {:trim, trimmed}} <- results, do: {id, trimmed}
    skipped = for {id, :skipped} <- results, do: id

    log_skipped(skipped)

    trimmed = write_trimmed_requests(to_write)

    %{trimmed: trimmed, trim_skipped: length(skipped), trim_gone: length(to_write) - trimmed}
  end

  # One line per tick, not per row: legacy rows can be skipped in bulk.
  defp log_skipped([]), do: :ok

  defp log_skipped(ids = [first | _]) do
    Logger.info(
      "FinishedJobRequestTrimmer: left #{length(ids)} requests untrimmed, " <>
        "git env vars would change (first: #{first})"
    )
  end

  defp trim(request) do
    case JobRequest.finished_payload(request) do
      ^request ->
        :unchanged

      trimmed ->
        if same_git_vars?(request, trimmed), do: {:trim, trimmed}, else: :skipped
    end
  end

  @doc """
  The request to store on a copy of `original` (Job.create_copy/2).

  A copy keeps the original's finished_at, so it can be inserted behind the
  cursor, where this worker never looks again (for example when a rebuild
  reads the original just before a tick trims it). A copy whose finished_at
  is not past the cursor (plus a margin) therefore gets the trimmed request
  right away, under the same guard as the worker. Any other copy keeps the
  full request: it is ahead of the cursor and is trimmed when the cursor gets
  there. Where the worker never ran there is no cursor and nothing is trimmed.

  The cursor is the :request mode's (FinishedJobRequestTrimmer). It never
  passes that worker's cutoff, so this never trims earlier than the worker
  would (by more than the margin), whatever cutoff the pod creating the copy
  is configured with.
  """
  def copy_request(%{request: request, finished_at: finished_at})
      when is_map(request) and not is_nil(finished_at) do
    with {:ok, cursor_finished_at} <- cursor_finished_at(@cursor_names.request),
         true <- behind_cursor?(finished_at, cursor_finished_at),
         {:trim, trimmed} <- trim(request) do
      trimmed
    else
      _ -> request
    end
  end

  def copy_request(%{request: request}), do: request

  # The margin covers a copy that commits after a tick read its batch and
  # moved the cursor past the copy's finished_at.
  defp behind_cursor?(finished_at, cursor_finished_at) do
    limit = NaiveDateTime.add(cursor_finished_at, @copy_margin_seconds, :second)

    NaiveDateTime.compare(to_naive(finished_at), limit) == :lt
  end

  defp cursor_finished_at(name) do
    if cursors_table?() do
      from(c in "job_cleanup_cursors", where: c.name == ^name, select: c.finished_at)
      |> Repo.one()
      |> case do
        nil -> :none
        finished_at -> {:ok, to_naive(finished_at)}
      end
    else
      :none
    end
  end

  # A copy must not fail on this optimisation when the cursors table does
  # not exist (its migration not run yet). Checked up front instead of
  # rescuing the query: Job.create_copy/2 runs inside the schedule
  # transaction, and a failed query aborts that transaction.
  defp cursors_table? do
    %{rows: [[exists]]} =
      Ecto.Adapters.SQL.query!(Repo, "SELECT to_regclass('job_cleanup_cursors') IS NOT NULL", [])

    exists
  end

  # The trim cannot be undone, so it is only written when the public job API
  # would serve exactly the same git env vars from the trimmed request.
  defp same_git_vars?(request, trimmed) do
    Serializer.request_git_vars(request) == Serializer.request_git_vars(trimmed)
  rescue
    _ -> false
  end

  # One statement per tick. The rows are locked by claim/1, the state guard
  # only keeps the write as strict as the select. Returns the rows written.
  defp write_trimmed_requests([]), do: 0

  defp write_trimmed_requests(rows) do
    {ids, requests} = Enum.unzip(rows)

    %{num_rows: written} =
      Repo.query!(
        """
        UPDATE jobs AS j SET request = t.request
        FROM unnest($1::uuid[], $2::jsonb[]) AS t(id, request)
        WHERE j.id = t.id AND j.aasm_state = $3
        """,
        [Enum.map(ids, &dump_uuid/1), requests, Job.state_finished()]
      )

    written
  end

  defp ensure_cursor(worker, cutoff) do
    start =
      case worker.first_start do
        :cutoff -> to_naive(cutoff)
        :beginning -> @beginning
      end

    Repo.insert_all(
      "job_cleanup_cursors",
      [
        %{
          name: worker.cursor_name,
          finished_at: start,
          job_id: dump_uuid(@start_job_id),
          updated_at: now()
        }
      ],
      on_conflict: :nothing,
      conflict_target: :name
    )
  end

  # SKIP LOCKED: with more than one replica, only one of them works on a
  # cursor at a time; the others skip the tick.
  defp lock_cursor(name) do
    from(c in "job_cleanup_cursors",
      where: c.name == ^name,
      lock: "FOR UPDATE SKIP LOCKED",
      select: {c.finished_at, c.job_id}
    )
    |> Repo.one()
    |> case do
      nil -> nil
      {finished_at, job_id} -> {to_naive(finished_at), Ecto.UUID.cast!(job_id)}
    end
  end

  defp move_cursor(name, finished_at, id) do
    from(c in "job_cleanup_cursors", where: c.name == ^name)
    |> Repo.update_all(
      set: [
        finished_at: to_naive(finished_at),
        job_id: dump_uuid(id),
        updated_at: now()
      ]
    )
  end

  defp dump_uuid(id), do: Ecto.UUID.dump!(id)

  # job_cleanup_cursors and jobs.finished_at are timestamps without time zone,
  # in UTC. Precision is kept as is, never rounded.
  defp to_naive(dt = %DateTime{}), do: DateTime.to_naive(dt)
  defp to_naive(ndt = %NaiveDateTime{}), do: ndt

  defp now, do: NaiveDateTime.truncate(NaiveDateTime.utc_now(), :second)

  defp submit_metrics(metric, stats) do
    stats
    |> Map.delete(:cursor_lag_seconds)
    |> Enum.each(fn {key, value} -> Watchman.submit("#{metric}.#{key}", value, :count) end)

    Watchman.submit("#{metric}.cursor_lag_seconds", stats.cursor_lag_seconds)
  end

  #
  # Config
  #

  defp fetch_config(config_key) do
    case Application.fetch_env(:zebra, config_key) do
      {:ok, config} -> {:ok, config}
      :error -> {:error, "Worker configuration is missing"}
    end
  end

  def build(config) do
    with {:ok, mode} <- mode(config),
         {:ok, cutoff_days} <- positive(config, :cutoff_days),
         {:ok, batch_size} <- positive(config, :batch_size),
         {:ok, naptime} <- positive(config, :naptime),
         {:ok, longnaptime} <- positive(config, :longnaptime),
         {:ok, first_start} <- first_start(config) do
      {:ok,
       %__MODULE__{
         mode: mode,
         cursor_name: Keyword.get(config, :cursor_name, @cursor_names[mode]),
         cutoff_days: cutoff_days,
         batch_size: batch_size,
         naptime: naptime,
         longnaptime: longnaptime,
         first_start: first_start
       }}
    end
  end

  defp first_start(config) do
    case Keyword.get(config, :first_start, :cutoff) do
      value when value in [:cutoff, :beginning] -> {:ok, value}
      invalid -> {:error, "Invalid first_start: #{inspect(invalid)}"}
    end
  end

  defp mode(config) do
    case Keyword.get(config, :mode, :credentials) do
      mode when is_map_key(@cursor_names, mode) -> {:ok, mode}
      invalid -> {:error, "Invalid mode: #{inspect(invalid)}"}
    end
  end

  defp positive(config, key) do
    case Keyword.fetch(config, key) do
      {:ok, value} when is_integer(value) and value > 0 ->
        {:ok, value}

      {:ok, invalid} ->
        {:error, "Invalid #{key}: expected positive integer, got #{inspect(invalid)}"}

      :error ->
        {:error, "#{key} configuration is missing"}
    end
  end
end
