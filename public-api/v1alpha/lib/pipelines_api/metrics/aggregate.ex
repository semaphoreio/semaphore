defmodule PipelinesAPI.Metrics.Aggregate do
  @moduledoc """
  The filterable metrics queries over many jobs, scoped to one project the
  caller can view (`project`, id or name):

  - GET /metrics/jobs: runs of jobs, or groups of them (`group_by`).
  - GET /metrics/commands: commands across jobs (`command`, `match`).
  - GET /metrics/usage: daily totals, allocated vs used.
  """

  alias PipelinesAPI.Metrics.Common

  @jobs ~w(pipeline_id job_name branch result machine_type from to group_by sort limit page_token)
  @commands ~w(job_id command match exit) ++ @jobs
  @usage ~w(machine_type from to group_by limit)

  def allowed(:jobs), do: @jobs
  def allowed(:commands), do: @commands
  def allowed(:usage), do: @usage

  def respond(conn, kind) do
    Common.forward(
      conn,
      "/internal/v1/metrics/#{kind}",
      [{"project_id", conn.assigns.metrics_project_id}],
      allowed(kind)
    )
  end
end
