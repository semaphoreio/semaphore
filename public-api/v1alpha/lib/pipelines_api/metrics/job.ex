defmodule PipelinesAPI.Metrics.Job do
  @moduledoc """
  GET /metrics/jobs/:job_id: a job's CPU, memory, disk and network totals and
  one row per command (`sort`, `limit`).
  """

  use Plug.Builder

  alias PipelinesAPI.JobsClient
  alias PipelinesAPI.Pipelines.Common, as: RespCommon
  alias PipelinesAPI.Metrics.Common

  plug(:track_request_metrics)
  plug(:feature_enabled)
  plug(:describe_job)
  plug(:authorize)
  plug(:respond)

  defdelegate track_request_metrics(conn, opts), to: Common
  defdelegate feature_enabled(conn, opts), to: Common

  def describe_job(conn, _opts) do
    case JobsClient.describe(%{"job_id" => conn.params["job_id"]}) do
      {:ok, job} -> assign(conn, :job, job)
      error -> error |> RespCommon.respond(conn) |> halt()
    end
  end

  def authorize(conn, _opts), do: Common.authorize_project(conn, conn.assigns.job.project_id)

  def respond(conn, _opts) do
    Common.forward(conn, "/internal/v1/metrics/jobs/" <> conn.assigns.job.id, [], [
      "sort",
      "limit"
    ])
  end
end
