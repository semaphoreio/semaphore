defmodule PipelinesAPI.Metrics.JobSeries do
  @moduledoc """
  GET /metrics/jobs/:job_id/series: the job's usage over time in columns;
  `points` for a finished job, `since` (the previous cursor) while it runs.
  """

  use Plug.Builder

  alias PipelinesAPI.Metrics.{Common, Job}

  plug(:track_request_metrics)
  plug(:feature_enabled)
  plug(:describe_job)
  plug(:authorize)
  plug(:respond)

  defdelegate track_request_metrics(conn, opts), to: Common
  defdelegate feature_enabled(conn, opts), to: Common
  defdelegate describe_job(conn, opts), to: Job
  defdelegate authorize(conn, opts), to: Job

  def respond(conn, _opts) do
    path = "/internal/v1/metrics/jobs/" <> conn.assigns.job.id <> "/series"
    Common.forward(conn, path, [], ["points", "since"])
  end
end
