defmodule Ppl.Retention.Deleter.Queries do
  @moduledoc """
  Database queries for deleting expired pipeline records and emitting deletion events.
  """

  import Ecto.Query

  require Logger

  alias Ppl.EctoRepo
  alias Ppl.LatestWfs.Model.LatestWfs
  alias Ppl.PplRequests.Model.PplRequests
  alias Ppl.PplRequests.Model.PplRequestsQueries
  alias Ppl.Retention.Events
  alias Ppl.Retention.Policy.Queries, as: PolicyQueries

  @type record :: {pipeline_id :: String.t(), workflow_id :: String.t(), request_args :: map()}
  @type cursor :: {NaiveDateTime.t(), String.t()} | nil

  @doc """
  Deletes up to `limit` expired records and emits deletion events.

  Fetch and delete happen in a single transaction with FOR UPDATE SKIP LOCKED
  to prevent concurrent workers from processing the same records. Events are
  published after the transaction commits so that count_pipelines_in_workflow
  sees the records as gone.

  Returns `{:ok, count}` where count is the number of deleted records.
  """
  @spec delete_expired_batch(pos_integer()) :: {:ok, non_neg_integer()} | {:error, term()}
  def delete_expired_batch(limit) do
    with {:ok, records} <- fetch_and_delete(fn -> fetch_expired_records(limit) end) do
      publish_pipeline_events(records)
      publish_workflow_events(records)
      {:ok, length(records)}
    end
  rescue
    e -> {:error, e}
  end

  @doc """
  Watermark mode: deletes up to `limit` unmarked records of `org_id` inserted
  before `cutoff`, oldest first, starting after `cursor`.

  Returns `{:ok, count, next_cursor}`.
  """
  @spec delete_before_cutoff(String.t(), NaiveDateTime.t(), pos_integer(), cursor()) ::
          {:ok, non_neg_integer(), cursor()} | {:error, term()}
  def delete_before_cutoff(org_id, cutoff, limit, cursor \\ nil) do
    fetch = fn -> fetch_records_before(org_id, cutoff, limit, cursor) end

    with {:ok, rows} <- fetch_and_delete(fetch) do
      records = Enum.map(rows, fn {id, wf_id, request_args, _} -> {id, wf_id, request_args} end)
      publish_pipeline_events(records)
      publish_workflow_events(records)
      {:ok, length(rows), next_cursor(rows, cursor)}
    end
  rescue
    e -> {:error, e}
  end

  defp next_cursor([], cursor), do: cursor

  defp next_cursor(rows, _cursor) do
    rows
    |> Enum.map(fn {id, _, _, inserted_at} -> {inserted_at, id} end)
    |> PolicyQueries.last_row()
  end

  defp fetch_and_delete(fetch) do
    EctoRepo.transaction(fn ->
      records = fetch.()
      delete_records(records)
      records
    end)
  end

  # `expires_at IS NULL` keeps the scan on the marking partial index; rows that
  # are already marked go through delete_expired_batch/1.
  defp fetch_records_before(org_id, cutoff, limit, cursor) do
    from(pr in PplRequests,
      where: fragment("?->>?", pr.request_args, "organization_id") == ^org_id,
      where: pr.inserted_at < ^cutoff,
      where: is_nil(pr.expires_at),
      order_by: [asc: pr.inserted_at, asc: pr.id],
      select: {pr.id, pr.wf_id, pr.request_args, pr.inserted_at},
      limit: ^limit,
      lock: "FOR UPDATE SKIP LOCKED"
    )
    |> PolicyQueries.after_cursor(cursor)
    |> EctoRepo.all()
  end

  defp fetch_expired_records(limit) do
    now = NaiveDateTime.utc_now()

    from(pr in PplRequests,
      where: pr.expires_at < ^now,
      select: {pr.id, pr.wf_id, pr.request_args},
      limit: ^limit,
      lock: "FOR UPDATE SKIP LOCKED"
    )
    |> EctoRepo.all()
  end

  defp delete_records([]), do: :ok

  defp delete_records(records) do
    ids = Enum.map(records, &elem(&1, 0))
    Enum.each(ids, &Block.delete_blocks_from_ppl/1)
    from(pr in PplRequests, where: pr.id in ^ids) |> EctoRepo.delete_all()
    :ok
  end

  defp publish_pipeline_events(records) do
    Enum.each(records, fn {pipeline_id, workflow_id, request_args} ->
      {org_id, project_id, artifact_store_id} = extract_ids(request_args)

      case Events.publish_pipeline_deleted(pipeline_id, workflow_id, org_id, project_id, artifact_store_id) do
        :ok ->
          Watchman.increment({"retention.ppl_deleted.success", [org_id]})
          :ok
        {:error, reason} ->
          Watchman.increment({"retention.ppl_deleted.failure", [org_id]})
          Logger.error("[Retention] ppl_id=#{pipeline_id} Failed to publish pipeline deleted: #{inspect(reason)}")
      end
    end)
  end

  defp publish_workflow_events(records) do
    records
    |> unique_workflows()
    |> Enum.each(fn {workflow_id, request_args} ->
      maybe_publish_workflow_deleted(workflow_id, request_args)
    end)
  end

  defp maybe_publish_workflow_deleted(workflow_id, request_args) do
    case PplRequestsQueries.count_pipelines_in_workflow(workflow_id) do
      {:ok, 0} ->
        {org_id, project_id, artifact_store_id} = extract_ids(request_args)
        delete_latest_workflow(workflow_id)

        case Events.publish_workflow_deleted(workflow_id, org_id, project_id, artifact_store_id) do
          :ok ->
            Watchman.increment({"retention.wf_deleted.success", [org_id]})
            :ok
          {:error, reason} ->
            Watchman.increment({"retention.wf_deleted.failure", [org_id]})
            Logger.error("[Retention] wf_id=#{workflow_id} Failed to publish workflow deleted: #{inspect(reason)}")
        end

      {:ok, _} ->
        :ok

      {:error, reason} ->
        Watchman.increment({"retention.wf_deleted.error"})
        Logger.error("[Retention] wf_id=#{workflow_id} Failed to count pipelines for workflow: #{inspect(reason)}")
    end
  end

  defp delete_latest_workflow(workflow_id) do
    from(lw in LatestWfs, where: lw.wf_id == ^workflow_id)
    |> EctoRepo.delete_all()
  end

  defp unique_workflows(records) do
    Enum.reduce(records, %{}, fn {_, workflow_id, request_args}, acc ->
      if workflow_id && workflow_id != "" do
        Map.put_new(acc, workflow_id, request_args || %{})
      else
        acc
      end
    end)
  end

  defp extract_ids(nil), do: {nil, nil, nil}

  defp extract_ids(request_args) do
    {
      Map.get(request_args, "organization_id"),
      Map.get(request_args, "project_id"),
      Map.get(request_args, "artifact_store_id")
    }
  end
end
