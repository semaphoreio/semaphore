defmodule RepositoryHub.BuildStatusGuard do
  @moduledoc """
  Cross-instance ordering guard for commit status delivery.

  One row per (repository_id, commit_sha, context, source_id) records the last
  delivered state and an in-flight lease. `claim/1` decides under a row lock
  (`SELECT ... FOR UPDATE` inside a transaction): it acquires the lease unless
  another delivery currently holds it (`:busy`), a PENDING status arrives
  after a terminal state was already delivered (`:skip`), the same terminal
  status was already delivered (`:duplicate`), or the caller asked
  to suppress a status that isn't reconciling an outstanding PENDING
  (`:suppressed`). The provider call
  happens outside the transaction; `finalize/2` and `release/2` complete or
  abandon the lease, using the claim timestamp as a fencing token so an
  expired claimant cannot overwrite newer state. Lease arithmetic uses the
  database clock, never the pods'.

  Requests without a source_id are not guarded. If the guard table does not
  exist yet (migration not run), operations return
  `{:error, :guard_unavailable}` so callers can deliver unguarded. A malformed
  repository_id returns `{:error, :invalid_key}` so the caller's own request
  validation can reject it instead of the guard crashing.

  The rows also record which pipelines wrote a check-run
  (`mark_check_run/1`), so the commit-status path knows whether a commit has
  one to mirror to (`check_run_on_commit?/1`) without asking GitHub.
  """

  import Ecto.Query

  alias InternalApi.Repository.CreateBuildStatusRequest
  alias RepositoryHub.Model.BuildStatusGuards
  alias RepositoryHub.Repo

  require Logger

  @terminal_states ~w(SUCCESS FAILURE STOPPED)
  @lease_seconds 90
  @digest_column_key {__MODULE__, :digest_column_missing_until}
  @digest_column_probe_ms 60_000
  @busy_message "Status delivery for this check is already in progress"

  @doc """
  Acquires the delivery lease for the request's check.

  Returns `{:ok, fence}` when the caller may deliver, `:skip` when the status
  is a stale PENDING that must not be delivered, `:duplicate` when the last
  delivery for this check had the same terminal state, description and url,
  `:suppressed` when the caller asked for suppression and no PENDING is
  outstanding for this check, `:busy` when another delivery for the same check
  is in flight, or an error tuple.

  A suppressed terminal state is still delivered when the last delivered state
  is PENDING, so a suppression decision that flipped mid-pipeline cannot leave
  a check pending forever.
  """
  @spec claim(CreateBuildStatusRequest.t()) ::
          {:ok, DateTime.t()} | :skip | :duplicate | :suppressed | :busy | {:error, term}
  def claim(request) do
    with {:ok, key} <- key(request) do
      with_digest(fn digest? ->
        ensure_row(key)
        {row, db_now} = lock_row(key, digest?)
        decide(key, request, row, db_now)
      end)
    end
  end

  # Runs without last_digest while the column is missing, so deliveries work
  # when repository_hub starts before the front pods have migrated.
  defp with_digest(fun) do
    if digest_column_missing?() do
      transaction(fn -> fun.(false) end)
    else
      case transaction(fn -> fun.(true) end) do
        {:error, %Postgrex.Error{postgres: %{code: :undefined_column}}} ->
          remember_missing_digest_column()
          transaction(fn -> fun.(false) end)

        result ->
          result
      end
    end
  end

  # Monotonic time can be negative, so "never seen missing" is nil, not 0.
  defp digest_column_missing? do
    case :persistent_term.get(@digest_column_key, nil) do
      nil -> false
      probe_at -> probe_at > System.monotonic_time(:millisecond)
    end
  end

  # Probing again only once the interval passed keeps the window before the
  # migration from costing a failed transaction per delivery.
  defp remember_missing_digest_column do
    Watchman.increment("build_status_guard.digest_column_missing")

    Logger.warning("[BuildStatusGuard] last_digest column is missing, repeated statuses are delivered again")

    :persistent_term.put(
      @digest_column_key,
      System.monotonic_time(:millisecond) + @digest_column_probe_ms
    )
  end

  @doc false
  def forget_missing_digest_column, do: :persistent_term.erase(@digest_column_key)

  # Selects only the columns the decision reads, so claiming never depends on
  # a column added later (has_check_run): repository_hub can start before the
  # front pods have migrated, and a missing column would fail every delivery.
  defp lock_row(key, digest?) do
    columns = [:last_state, :claimed_at] ++ if(digest?, do: [:last_digest], else: [])

    key
    |> by_key()
    |> lock("FOR UPDATE")
    |> select([g], {map(g, ^columns), fragment("now()")})
    |> Repo.one!()
  end

  # The lease check comes before any suppression call: last_state is written by
  # finalize/2 after the provider call, so a delivery in flight looks exactly
  # like "nothing recorded". Serializing here is what lets a suppressed
  # terminal see the PENDING it has to reconcile.
  defp decide(key, request, row, db_now) do
    cond do
      live_lease?(row, db_now) -> :busy
      request.suppress == true -> suppressed_outcome(key, request, row, db_now)
      stale_pending?(request, row) -> :skip
      delivered?(request, row) -> :duplicate
      true -> claim_lease(key, row, db_now)
    end
  end

  # last_digest is set by finalize/2 and cleared by every later claim, so a
  # match means this status was the last thing delivered for the check.
  defp delivered?(%{status: status} = request, row) when is_atom(status) do
    state = Atom.to_string(status)

    state in @terminal_states and row.last_state == state and
      Map.get(row, :last_digest) == digest(request)
  end

  # An unknown enum value decodes as an integer; request validation rejects it.
  defp delivered?(_request, _row), do: false

  # The description is covered because a pipeline status is sent again in the
  # same state with its test summary.
  defp digest(request) do
    :sha256
    |> :crypto.hash([request.description, 0, request.url])
    |> Base.encode16(case: :lower)
  end

  # A suppressed terminal still records the state it stood for, so a PENDING
  # arriving later is recognised as stale instead of being delivered with
  # nothing left to terminate it. A suppressed PENDING records nothing, or a
  # later suppressed terminal would think a pending is outstanding.
  defp suppressed_outcome(key, request, row, db_now) do
    cond do
      request.status == :PENDING ->
        :suppressed

      outstanding_delivery?(row) ->
        claim_lease(key, row, db_now)

      true ->
        record_suppressed_state(key, request.status, row, db_now)
        :suppressed
    end
  end

  # A recorded PENDING is outstanding, and so is a claim that was never
  # finalized: it may have reached the provider before stalling, and its fence
  # still matches, so recording state under it would be undone when it wakes.
  # Either way the terminal has to be delivered, taking over the lease.
  defp outstanding_delivery?(%{last_state: "PENDING"}), do: true
  defp outstanding_delivery?(%{claimed_at: claimed_at}), do: not is_nil(claimed_at)

  defp stale_pending?(%{status: :PENDING}, %{last_state: last_state}),
    do: last_state in @terminal_states

  defp stale_pending?(_request, _row), do: false

  @doc """
  Records the delivered state and clears the lease. A stale fence is a no-op.
  """
  @spec finalize(CreateBuildStatusRequest.t(), DateTime.t()) :: :ok | {:error, term}
  def finalize(request, fence) do
    case key(request) do
      {:ok, key} ->
        state = Atom.to_string(request.status)

        with_digest(fn digest? ->
          key
          |> by_key()
          |> where([g], g.claimed_at == ^fence)
          |> update([g],
            set: [last_state: ^state, claimed_at: nil, updated_at: fragment("now()")]
          )
          |> set_digest(digest(request), digest?)
          |> Repo.update_all([])
          |> case do
            {0, _} ->
              Watchman.increment("build_status_guard.stale_fence")

              Logger.warning(
                "[BuildStatusGuard] stale fence on finalize, state not recorded " <>
                  "repository_id=#{key.repository_id} commit_sha=#{key.commit_sha} " <>
                  "context=#{key.context} source_id=#{key.source_id}"
              )

              :ok

            {_, _} ->
              :ok
          end
        end)

      {:error, :invalid_key} ->
        :ok
    end
  end

  @doc """
  Clears the lease without recording a delivery (the send failed). A stale
  fence is a no-op.
  """
  @spec release(CreateBuildStatusRequest.t(), DateTime.t()) :: :ok | {:error, term}
  def release(request, fence) do
    case key(request) do
      {:ok, key} ->
        transaction(fn ->
          key
          |> by_key()
          |> where([g], g.claimed_at == ^fence)
          |> update([g], set: [claimed_at: nil, updated_at: fragment("now()")])
          |> Repo.update_all([])

          :ok
        end)

      {:error, :invalid_key} ->
        :ok
    end
  end

  @doc """
  Records that the request's pipeline writes a check-run for its commit and
  context. Called before the write, so a check-run that lands is never
  unrecorded; a write that then fails leaves the mark, which only costs a
  GitHub lookup later. Creates the row when needed, so requests that skip
  `claim/1` (no source_id, guard unavailable) are recorded too.

  Marked rows are kept 30 days instead of 7
  (`RepositoryHub.BuildStatusGuardCleanupWorker`), which is what lets
  `check_run_on_commit?/1` answer without asking GitHub.
  """
  @spec mark_check_run(CreateBuildStatusRequest.t()) :: :ok | {:error, term}
  def mark_check_run(request) do
    with {:ok, key} <- key(request) do
      transaction(fn ->
        Repo.insert_all(
          BuildStatusGuards,
          [Map.merge(key, %{has_check_run: true, updated_at: DateTime.utc_now()})],
          on_conflict: [set: [has_check_run: true, updated_at: DateTime.utc_now()]],
          conflict_target: [:repository_id, :commit_sha, :context, :source_id]
        )

        :ok
      end)
    end
  end

  @doc """
  Whether any pipeline marked a check-run for the request's commit and
  context (`mark_check_run/1`) in the last 30 days. Check-runs are only ever
  written after a mark, so `false` means there is no check-run to mirror to,
  unless one is older than that.
  """
  @spec check_run_on_commit?(CreateBuildStatusRequest.t()) :: {:ok, boolean} | {:error, term}
  def check_run_on_commit?(request) do
    with {:ok, key} <- key(request) do
      transaction(fn ->
        from(g in BuildStatusGuards,
          where:
            g.repository_id == ^key.repository_id and g.commit_sha == ^key.commit_sha and
              g.context == ^key.context and g.has_check_run == true
        )
        |> Repo.exists?()
      end)
      |> case do
        found? when is_boolean(found?) -> {:ok, found?}
        error -> error
      end
    end
  end

  @doc """
  The error message callers get when a claim is `:busy`. The endpoint uses it to
  keep this expected, retried outcome out of Sentry.
  """
  @spec busy_message() :: String.t()
  def busy_message, do: @busy_message

  @doc false
  def terminal_states, do: @terminal_states

  @doc false
  def lease_seconds, do: @lease_seconds

  defp key(request) do
    case Ecto.UUID.cast(request.repository_id) do
      {:ok, repository_id} ->
        {:ok,
         %{
           repository_id: repository_id,
           commit_sha: request.commit_sha,
           context: request.context,
           source_id: request.source_id
         }}

      :error ->
        {:error, :invalid_key}
    end
  end

  defp by_key(key) do
    from(g in BuildStatusGuards,
      where:
        g.repository_id == ^key.repository_id and g.commit_sha == ^key.commit_sha and
          g.context == ^key.context and g.source_id == ^key.source_id
    )
  end

  # updated_at only feeds retention cleanup, so the app clock is precise
  # enough here; lease decisions always use the database clock.
  defp ensure_row(key) do
    Repo.insert_all(
      BuildStatusGuards,
      [Map.put(key, :updated_at, DateTime.utc_now())],
      on_conflict: :nothing
    )
  end

  defp claim_lease(key, row, db_now) do
    {1, _} =
      key
      |> by_key()
      |> update([g], set: [claimed_at: ^db_now, updated_at: ^db_now])
      |> set_digest(nil, Map.has_key?(row, :last_digest))
      |> Repo.update_all([])

    {:ok, db_now}
  end

  # A state recorded here was not delivered, so the digest of an earlier
  # delivery in another state must not stay to match it.
  defp record_suppressed_state(key, status, row, db_now) do
    state = Atom.to_string(status)
    stale_digest? = Map.has_key?(row, :last_digest) and row.last_state != state

    {1, _} =
      key
      |> by_key()
      |> update([g], set: [last_state: ^state, updated_at: ^db_now])
      |> set_digest(nil, stale_digest?)
      |> Repo.update_all([])

    :ok
  end

  defp set_digest(query, digest, true), do: update(query, [g], set: [last_digest: ^digest])
  defp set_digest(query, _digest, false), do: query

  defp live_lease?(%{claimed_at: nil}, _db_now), do: false

  defp live_lease?(%{claimed_at: claimed_at}, db_now),
    do: DateTime.diff(db_now, claimed_at, :microsecond) < @lease_seconds * 1_000_000

  defp transaction(fun) do
    case Repo.transaction(fun) do
      {:ok, result} -> result
      {:error, reason} -> {:error, reason}
    end
  rescue
    error in Postgrex.Error ->
      case error.postgres do
        %{code: :undefined_table} -> {:error, :guard_unavailable}
        _ -> {:error, error}
      end

    error ->
      {:error, error}
  end
end
