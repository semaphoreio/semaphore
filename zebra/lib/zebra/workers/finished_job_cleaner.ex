defmodule Zebra.Workers.FinishedJobCleaner do
  @moduledoc """
  Drops data that finished jobs no longer need, once they are older than a
  cutoff (3 days by default):

    - agent_auth_token: still needed by post-job processing for a while
      after the job finishes, so it is not cleared at finish.
    - private_ssh_key: already cleared when the job finishes; cleared here
      too for rows written before that.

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

  Metrics: scanned, cleaned and lock_skipped rows per tick, locked ticks
  (another replica holds the cursor) and cursor_lag_seconds, how far the
  cursor is behind the cutoff (0 once caught up).
  """

  require Logger
  import Ecto.Query

  alias Zebra.LegacyRepo, as: Repo
  alias Zebra.Models.Job

  @cursor_name "finished_job_cleaner"
  # first_start: :beginning starts a new cursor at the oldest job instead
  # of at the cutoff (tests, or a deliberate full pass)
  @beginning ~N[1970-01-01 00:00:00]
  @start_job_id "00000000-0000-0000-0000-000000000000"

  defstruct [:cursor_name, :cutoff_days, :batch_size, :naptime, :longnaptime, :first_start]

  def start_link do
    with {:ok, config} <- fetch_config(),
         {:ok, worker} <- build(config) do
      pid = spawn_link(fn -> loop(worker) end)
      Logger.info("FinishedJobCleaner started with config: #{inspect(worker)}")
      {:ok, pid}
    else
      {:error, reason} ->
        Logger.error("Failed to start FinishedJobCleaner: #{reason}")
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
  Processes one batch. Returns
  {:ok, %{scanned: n, cleaned: m, lock_skipped: k, cursor_lag_seconds: s}},
  or {:ok, :locked} when another instance holds the cursor.
  """
  def tick(worker) do
    Watchman.benchmark("finished_job_cleaner.tick.duration", fn ->
      Repo.transaction(fn -> process_batch(worker) end)
    end)
    |> case do
      {:ok, {:ok, stats}} ->
        submit_metrics(stats)
        {:ok, stats}

      {:ok, :locked} ->
        Watchman.increment("finished_job_cleaner.locked")
        {:ok, :locked}

      {:error, reason} ->
        Logger.error("FinishedJobCleaner tick failed: #{inspect(reason)}")
        {:error, reason}
    end
  rescue
    e ->
      Logger.error("FinishedJobCleaner tick raised: #{inspect(e)}")
      {:error, e}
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
        cleaned = clean(processed)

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
         %{
           scanned: length(processed),
           cleaned: cleaned,
           lock_skipped: lock_skipped,
           cursor_lag_seconds: cursor_lag(cursor, cutoff, caught_up?)
         }}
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

  defp submit_metrics(stats) do
    Watchman.submit("finished_job_cleaner.scanned", stats.scanned, :count)
    Watchman.submit("finished_job_cleaner.cleaned", stats.cleaned, :count)
    Watchman.submit("finished_job_cleaner.lock_skipped", stats.lock_skipped, :count)
    Watchman.submit("finished_job_cleaner.cursor_lag_seconds", stats.cursor_lag_seconds)
  end

  #
  # Config
  #

  defp fetch_config do
    case Application.fetch_env(:zebra, __MODULE__) do
      {:ok, config} -> {:ok, config}
      :error -> {:error, "Worker configuration is missing"}
    end
  end

  def build(config) do
    with {:ok, cutoff_days} <- positive(config, :cutoff_days),
         {:ok, batch_size} <- positive(config, :batch_size),
         {:ok, naptime} <- positive(config, :naptime),
         {:ok, longnaptime} <- positive(config, :longnaptime),
         {:ok, first_start} <- first_start(config) do
      {:ok,
       %__MODULE__{
         cursor_name: Keyword.get(config, :cursor_name, @cursor_name),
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
