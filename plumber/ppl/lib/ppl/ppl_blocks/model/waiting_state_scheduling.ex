defmodule Ppl.PplBlocks.Model.WaitingStateScheduling do
  @moduledoc """
  Find ready ppl_block - ppl_block ready for scheduling.

  `get_ready_block/0` searches through waiting ppl_blocks of all running
  pipelines and through ppl_blocks with termination request, it is used only as
  a periodic safety net.
  `get_ready_block/1` searches only through ppl_blocks of the given pipeline and
  is used for event-driven scheduling (see Ppl.PplBlocks.WaitingDrain).
  """

  alias Ppl.Query2Ecto.STM
  alias Ppl.PplBlocks.Model.PplBlocks
  alias Ppl.EctoRepo, as: Repo
  alias Util.Metrics

  def get_ready_block do
    Metrics.benchmark("Ppl.ppl_blk.waiting_STM", "enter_scheduling",  fn ->
      in_transaction(&do_get_ready_block/0)
    end)
  end

  def get_ready_block(ppl_id) do
    Metrics.benchmark("Ppl.ppl_blk.waiting_STM", "enter_scheduling_ppl",  fn ->
      in_transaction(fn -> do_get_ready_block(ppl_id) end)
    end)
  end

  defp in_transaction(fun) do
    with {:ok, resp} <- Repo.transaction(fun), do: resp
  end

  def do_get_ready_block do
    case claim(terminate_requested_ppl_block_query()) do
      {:ok, []} -> claim(running_ppls_ready_ppl_block_query())
      resp -> resp
    end
  end

  defp claim(select_query) do
    select_query
    |> ready_ppl_block_update_query()
    |> Repo.query([NaiveDateTime.utc_now()])
    |> STM.load(PplBlocks)
  end

  def do_get_ready_block(ppl_id) do
    not_ready_ppl_blocks_query()
    |> ready_ppl_block_query("pb.ppl_id = $2 AND")
    |> ready_ppl_block_update_query()
    |> Repo.query([NaiveDateTime.utc_now(), Ecto.UUID.dump!(ppl_id)])
    |> STM.load(PplBlocks)
  end

  def ready_ppl_block_update_query(select_query) do "
    UPDATE pipeline_blocks AS ppl_blk
    SET in_scheduling = true, updated_at = $1
    FROM (#{select_query}) AS subquery
    WHERE ppl_blk.id = subquery.id and ppl_blk.in_scheduling = false
    RETURNING ppl_blk.*, subquery.updated_at as old_update_time
  " end

  defp ready_ppl_block_query(not_ready_ppl_blocks_query, ppl_filter) do "
    SELECT pb.*
    FROM pipeline_blocks AS pb
    JOIN pipelines as ppl
      ON pb.ppl_id = ppl.ppl_id
    WHERE #{ppl_filter} pb.in_scheduling = false AND
      pb.state = 'waiting' AND (
        (
        /* Do not consider pipelines that are stil in state transition. */
        ppl.state = 'running' AND
        NOT EXISTS (#{not_ready_ppl_blocks_query})
        )
      OR
        pb.terminate_request IS NOT NULL
      )
    ORDER BY pb.updated_at ASC
    LIMIT 1
    FOR UPDATE OF pb SKIP LOCKED
  " end

  # Uses the partial index pipeline_blocks_waiting_terminate_requested_index.
  defp terminate_requested_ppl_block_query do "
    SELECT pb.*
    FROM pipeline_blocks AS pb
    WHERE pb.in_scheduling = false AND
      pb.state = 'waiting' AND
      pb.terminate_request IS NOT NULL
    ORDER BY pb.updated_at ASC
    LIMIT 1
    FOR UPDATE OF pb SKIP LOCKED
  " end

  # Both OFFSET 0 keep the planner from flattening the subqueries, so the search
  # reads only ppl_blocks of running pipelines whatever the row estimates are.
  defp running_ppls_ready_ppl_block_query do "
    SELECT pb.*
    FROM pipeline_blocks AS pb
    WHERE pb.id = ANY(ARRAY(
        SELECT ready.id
        FROM (
          SELECT ppl.ppl_id
          FROM pipelines AS ppl
          WHERE ppl.state = 'running'
          OFFSET 0
        ) AS running
        CROSS JOIN LATERAL (
          SELECT b.id, b.in_scheduling, b.state, b.terminate_request
          FROM pipeline_blocks AS b
          WHERE b.ppl_id = running.ppl_id
          OFFSET 0
        ) AS ready
        WHERE ready.in_scheduling = false AND
          ready.state = 'waiting' AND
          ready.terminate_request IS NULL AND
          NOT EXISTS (
            SELECT 1
            FROM pipeline_block_connections AS connections
            JOIN pipeline_blocks AS dependencies
              ON connections.dependency = dependencies.id
            WHERE connections.target = ready.id AND
              dependencies.state NOT IN ('done')
          )
      )) AND
      pb.in_scheduling = false AND
      pb.state = 'waiting'
    ORDER BY pb.updated_at ASC
    LIMIT 1
    FOR UPDATE OF pb SKIP LOCKED
  " end

  # Get ppl_blocks that are in WAITING state but not ready to run.
  # Not ready to run == at least one of its dependencies is not in DONE state
  defp not_ready_ppl_blocks_query do "
    SELECT targets.id
    FROM pipeline_blocks AS targets
    JOIN pipeline_block_connections AS connections
      ON targets.id = connections.target
    JOIN pipeline_blocks AS dependencies
      ON connections.dependency = dependencies.id
    WHERE targets.state = 'waiting' AND
      dependencies.state NOT IN ('done') and targets.id = pb.id
  " end
end
