defmodule HooksProcessor.Retention.Queries do
  @moduledoc """
  Marks hooks for expiration from an organization's retention policy and
  deletes the expired ones that no build refers to any more.

  Known limit: a rerun or promotion of a workflow old enough to expire has no
  build until its first block starts. A hook deleted in that gap fails the
  new pipeline.
  """

  import Ecto.Query

  alias HooksProcessor.EctoRepo, as: Repo

  # Read without the Hooks schema: hook processing must not depend on expires_at,
  # which a github_hooks migration adds on its own schedule.
  @table "workflows"
  @postpone_seconds 86_400

  @doc """
  Hooks of `org_id` received before `cutoff` get `expires_at`, the ones
  received since lose it. Stops starting new batches after `budget_ms`; the
  next policy message carries on from there. Returns `{marked, unmarked}`.
  """
  @spec mark_expiring(String.t(), NaiveDateTime.t(), NaiveDateTime.t(), pos_integer(), non_neg_integer()) ::
          {non_neg_integer(), non_neg_integer()}
  def mark_expiring(org_id, cutoff, expires_at, batch_size, budget_ms) do
    deadline = System.monotonic_time(:millisecond) + budget_ms
    organization_hooks = from(h in @table, where: h.organization_id == type(^org_id, Ecto.UUID))

    marked =
      organization_hooks
      |> where([h], h.created_at < ^cutoff and is_nil(h.expires_at))
      |> update_in_batches([expires_at: expires_at], batch_size, deadline, 0)

    unmarked =
      organization_hooks
      |> where([h], h.created_at >= ^cutoff and not is_nil(h.expires_at))
      |> update_in_batches([expires_at: nil], batch_size, deadline, 0)

    {marked, unmarked}
  end

  defp update_in_batches(query, changes, batch_size, deadline, acc) do
    ids = query |> select([h], h.id) |> limit(^batch_size)
    {count, _} = Repo.update_all(from(h in @table, where: h.id in subquery(ids)), set: changes)

    if count == 0 or System.monotonic_time(:millisecond) >= deadline do
      acc + count
    else
      update_in_batches(query, changes, batch_size, deadline, acc + count)
    end
  end

  @doc """
  Deletes up to `limit` expired hooks. A hook that a build still refers to
  (a rerun reuses the hook of the original workflow) is kept and tried again
  a day later. Returns `{:ok, {deleted, postponed}}`.
  """
  @spec delete_expired_batch(pos_integer(), NaiveDateTime.t()) ::
          {:ok, {non_neg_integer(), non_neg_integer()}} | {:error, term()}
  def delete_expired_batch(limit, now \\ NaiveDateTime.utc_now()) do
    sql = """
    WITH expired AS (
      SELECT w.id, EXISTS (SELECT 1 FROM builds b WHERE b.hook_id = w.id) AS in_use
      FROM workflows w
      WHERE w.expires_at < $1
      ORDER BY w.expires_at
      LIMIT $2
      FOR UPDATE OF w SKIP LOCKED
    ),
    deleted AS (
      DELETE FROM workflows USING expired
      WHERE workflows.id = expired.id AND NOT expired.in_use
      RETURNING 1
    ),
    postponed AS (
      UPDATE workflows SET expires_at = $3 FROM expired
      WHERE workflows.id = expired.id AND expired.in_use
      RETURNING 1
    )
    SELECT (SELECT count(*) FROM deleted), (SELECT count(*) FROM postponed)
    """

    retry_at = NaiveDateTime.add(now, @postpone_seconds, :second)

    case Ecto.Adapters.SQL.query(Repo, sql, [now, limit, retry_at]) do
      {:ok, %{rows: [[deleted, postponed]]}} -> {:ok, {deleted, postponed}}
      {:error, reason} -> {:error, reason}
    end
  end
end
