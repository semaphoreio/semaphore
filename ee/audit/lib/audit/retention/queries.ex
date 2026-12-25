defmodule Audit.Retention.Queries do
  @moduledoc """
  Database queries for marking audit events for expiration and deleting expired ones.
  """

  import Ecto.Query

  require Logger

  alias Audit.Event
  alias Audit.Repo
  alias Audit.Retention.Deletion

  @default_grace_period_days 15
  @min_grace_period_days 7
  @default_batch_size 1_000
  @min_batch_size 1
  # Well below the broker's delivery acknowledgement timeout (30 minutes by default).
  @default_time_limit_sec 900
  @expired_count_cap 100_000

  # --- Marking / Unmarking ---

  @doc """
  Applies retention policy for `org_id` with given `cutoff` date.

  - Events with `timestamp` on or after `cutoff` have their `expires_at` cleared
  - Events with `timestamp` before `cutoff` are marked with `expires_at = now + grace_period`

  Unmarking runs first. Each step stops once the time limit has passed, after at
  least one batch, and the next policy event for the organization continues where
  this one stopped.

  Returns `{marked_count, unmarked_count, status}`, where `status` is `:time_limit`
  if the time limit stopped the work and `:done` otherwise.
  """
  @spec mark_expiring(String.t(), DateTime.t()) ::
          {non_neg_integer(), non_neg_integer(), :done | :time_limit}
  def mark_expiring(org_id, cutoff) do
    expires_at = compute_expires_at()
    batch_size = batch_size()
    deadline = System.monotonic_time(:millisecond) + time_limit_sec() * 1_000

    {unmarked_count, unmark_status} = batch_unmark(org_id, cutoff, batch_size, deadline, 0)

    {marked_count, mark_status} = batch_mark(org_id, cutoff, expires_at, batch_size, deadline, 0)

    status = if :time_limit in [unmark_status, mark_status], do: :time_limit, else: :done

    {marked_count, unmarked_count, status}
  end

  defp batch_mark(org_id, cutoff, expires_at, batch_size, deadline, acc) do
    # `order_by: timestamp` lets the planner walk the
    # (org_id, timestamp) WHERE expires_at IS NULL partial index instead of
    # scanning the org's full retention window on every policy event.
    ids_subquery =
      from(e in Event,
        where: e.org_id == ^org_id,
        where: e.timestamp < ^cutoff,
        where: is_nil(e.expires_at),
        order_by: [asc: e.timestamp],
        select: e.id,
        limit: ^batch_size
      )

    update_query = from(e in Event, where: e.id in subquery(ids_subquery))
    {count, _} = Repo.update_all(update_query, set: [expires_at: expires_at])

    Watchman.submit({"retention.marked", []}, count, :count)

    cond do
      count == 0 -> {acc, :done}
      past?(deadline) -> {acc + count, :time_limit}
      true -> batch_mark(org_id, cutoff, expires_at, batch_size, deadline, acc + count)
    end
  end

  defp batch_unmark(org_id, cutoff, batch_size, deadline, acc) do
    # Mirrors batch_mark: ordering + the
    # (org_id, timestamp) WHERE expires_at IS NOT NULL partial index keep this
    # an index scan even when no rows match.
    base_query =
      from(e in Event,
        where: e.org_id == ^org_id,
        where: e.timestamp >= ^cutoff,
        where: not is_nil(e.expires_at),
        order_by: [asc: e.timestamp],
        select: e.id,
        limit: ^batch_size
      )

    update_query = from(e in Event, where: e.id in subquery(base_query))
    {count, _} = Repo.update_all(update_query, set: [expires_at: nil])

    Watchman.submit({"retention.unmarked", []}, count, :count)

    cond do
      count == 0 -> {acc, :done}
      past?(deadline) -> {acc + count, :time_limit}
      true -> batch_unmark(org_id, cutoff, batch_size, deadline, acc + count)
    end
  end

  defp past?(deadline), do: System.monotonic_time(:millisecond) >= deadline

  defp compute_expires_at do
    grace_period_seconds = grace_period_days() * 24 * 60 * 60

    DateTime.utc_now()
    |> DateTime.add(grace_period_seconds, :second)
    |> DateTime.truncate(:second)
  end

  defp grace_period_days do
    config = Application.get_env(:audit, __MODULE__, [])
    days = Keyword.get(config, :grace_period_days, @default_grace_period_days)

    if is_integer(days) and days >= @min_grace_period_days do
      days
    else
      @default_grace_period_days
    end
  end

  defp batch_size do
    config = Application.get_env(:audit, __MODULE__, [])
    value = Keyword.get(config, :batch_size, @default_batch_size)

    if is_integer(value) and value >= @min_batch_size do
      value
    else
      Logger.warning(
        "[Retention] invalid batch_size=#{inspect(value)} for #{inspect(__MODULE__)}, using #{@default_batch_size}"
      )

      @default_batch_size
    end
  end

  defp time_limit_sec do
    config = Application.get_env(:audit, __MODULE__, [])
    value = Keyword.get(config, :time_limit_sec, @default_time_limit_sec)

    if is_integer(value) and value >= 0 do
      value
    else
      Logger.warning(
        "[Retention] invalid time_limit_sec=#{inspect(value)} for #{inspect(__MODULE__)}, using #{@default_time_limit_sec}"
      )

      @default_time_limit_sec
    end
  end

  # --- Deletion ---

  @doc """
  Takes up to `limit` events where `expires_at` has passed. Deletes those of
  organizations for which `enabled?` returns true with a `timestamp` before
  `floor`, except events of an organization with a stream that are not exported
  yet. The others are unmarked so they leave the deletion queue instead of
  blocking it.

  The delete and its record in `retention_deletions` commit together: one row
  per organization for `run_id`, added to when the run already has one.

  `enabled?` is called once per organization before any row is locked, so a
  slow lookup holds no locks. The delete and the unmark then lock their rows
  with FOR UPDATE SKIP LOCKED and check `expires_at` and the export state again,
  so rows that changed in the meantime, or that another worker holds, are left
  alone.

  Returns `{:ok, %{deleted: deleted_count, unmarked: unmarked_count}}`, or
  `{:error, reason, %{deleted: deleted_count}}` when only the unmark failed.
  """
  @spec delete_expired_batch(pos_integer(), (String.t() -> boolean()), DateTime.t(), String.t()) ::
          {:ok, %{deleted: non_neg_integer(), unmarked: non_neg_integer()}}
          | {:error, term(), %{deleted: non_neg_integer()}}
          | {:error, term()}
  def delete_expired_batch(limit, enabled?, floor, run_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    expired = fetch_expired(limit, now)

    enabled_org_ids =
      expired
      |> Enum.map(fn {_id, org_id, _timestamp} -> org_id end)
      |> Enum.uniq()
      |> Enum.filter(enabled?)

    {to_delete, to_unmark} =
      Enum.split_with(expired, fn {_id, org_id, timestamp} ->
        org_id in enabled_org_ids and DateTime.compare(timestamp, floor) == :lt
      end)

    deleted = delete_and_record(ids(to_delete), now, run_id)

    case unmark_kept(ids(expired), ids(to_unmark), now) do
      {:ok, unmarked} -> {:ok, %{deleted: deleted, unmarked: unmarked}}
      {:error, reason} -> {:error, reason, %{deleted: deleted}}
    end
  rescue
    e in [Postgrex.Error, DBConnection.ConnectionError] -> {:error, e}
  end

  defp fetch_expired(limit, now) do
    from(e in Event,
      where: not is_nil(e.expires_at) and e.expires_at <= ^now,
      order_by: [asc: e.expires_at],
      select: {e.id, e.org_id, e.timestamp},
      limit: ^limit
    )
    |> Repo.all()
  end

  defp ids(events), do: Enum.map(events, fn {id, _org_id, _timestamp} -> id end)

  # An organization with a stream, whatever its status, keeps its events until
  # they are exported. An unknown export state counts as not exported.
  defp exported do
    dynamic(
      [e],
      fragment("? IS TRUE", e.streamed) or
        fragment("NOT EXISTS (SELECT 1 FROM streamers AS s WHERE s.org_id = ?)", e.org_id)
    )
  end

  defp still_expired(ids, now, condition) do
    from(e in Event,
      where: e.id in ^ids and e.expires_at <= ^now,
      where: ^condition,
      select: e.id,
      lock: "FOR UPDATE SKIP LOCKED"
    )
  end

  defp delete_and_record([], _now, _run_id), do: 0

  defp delete_and_record(ids, now, run_id) do
    {:ok, deleted} =
      Repo.transaction(fn ->
        {count, events} =
          from(e in Event,
            where: e.id in subquery(still_expired(ids, now, exported())),
            select: {e.org_id, e.timestamp}
          )
          |> Repo.delete_all()

        record_deletions(events, run_id, now)
        count
      end)

    deleted
  end

  defp record_deletions([], _run_id, _now), do: :ok

  defp record_deletions(events, run_id, now) do
    rows =
      events
      |> Enum.group_by(fn {org_id, _} -> org_id end, fn {_, timestamp} -> timestamp end)
      |> Enum.map(fn {org_id, timestamps} ->
        %{
          run_id: run_id,
          org_id: org_id,
          deleted: length(timestamps),
          oldest_event_at: Enum.min(timestamps, DateTime),
          newest_event_at: Enum.max(timestamps, DateTime),
          inserted_at: now,
          updated_at: now
        }
      end)

    Repo.insert_all(Deletion, rows,
      conflict_target: [:run_id, :org_id],
      on_conflict:
        from(d in Deletion,
          update: [
            set: [
              deleted: fragment("? + EXCLUDED.deleted", d.deleted),
              oldest_event_at: fragment("LEAST(?, EXCLUDED.oldest_event_at)", d.oldest_event_at),
              newest_event_at:
                fragment("GREATEST(?, EXCLUDED.newest_event_at)", d.newest_event_at),
              updated_at: fragment("EXCLUDED.updated_at")
            ]
          ]
        )
    )
  end

  # Unmarks the kept rows of the batch: those decided above, and those left
  # because their organization has a stream and they are not exported yet.
  defp unmark_kept([], _to_unmark_ids, _now), do: {:ok, 0}

  defp unmark_kept(ids, to_unmark_ids, now) do
    kept = dynamic([e], e.id in ^to_unmark_ids or not (^exported()))

    {count, _} =
      from(e in Event, where: e.id in subquery(still_expired(ids, now, kept)))
      |> Repo.update_all(set: [expires_at: nil])

    {:ok, count}
  rescue
    e in [Postgrex.Error, DBConnection.ConnectionError] -> {:error, e}
  end

  @doc """
  Returns a capped backlog count of currently expired rows.

  This is used for periodic telemetry only and is intentionally capped to keep
  the query bounded on very large tables.
  """
  @spec expired_count() :: {:ok, non_neg_integer(), boolean()} | {:error, term()}
  def expired_count do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    limited_expired_ids =
      from(e in Event,
        where: not is_nil(e.expires_at) and e.expires_at <= ^now,
        select: e.id,
        limit: ^@expired_count_cap
      )

    count =
      from(e in subquery(limited_expired_ids),
        select: count(e.id)
      )
      |> Repo.one()

    {:ok, count, count >= @expired_count_cap}
  rescue
    e in [Postgrex.Error, DBConnection.ConnectionError] ->
      {:error, e}
  end

  @spec expired_count_cap() :: pos_integer()
  def expired_count_cap do
    @expired_count_cap
  end
end
