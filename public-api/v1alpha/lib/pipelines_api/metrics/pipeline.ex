defmodule PipelinesAPI.Metrics.Pipeline do
  @moduledoc "GET /metrics/pipelines/:pipeline_id: one row per job of the pipeline, ranked."

  use Plug.Builder

  alias PipelinesAPI.PipelinesClient
  alias PipelinesAPI.Pipelines.Common, as: RespCommon
  alias PipelinesAPI.Metrics.Common

  plug(:track_request_metrics)
  plug(:feature_enabled)
  plug(:project_of_pipeline)
  plug(:authorize)
  plug(:respond)

  defdelegate track_request_metrics(conn, opts), to: Common
  defdelegate feature_enabled(conn, opts), to: Common

  @uuid ~r/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

  # The id ends up in the metrics service path: only a plain UUID gets that
  # far, downcased (the form the services store).
  def project_of_pipeline(conn, _opts) do
    id = String.downcase(conn.params["pipeline_id"] || "")

    if Regex.match?(@uuid, id) do
      conn |> assign(:pipeline_id, id) |> lookup_project()
    else
      RespCommon.respond({:error, {:not_found, "Not found"}}, conn) |> halt()
    end
  end

  defp lookup_project(conn) do
    case PipelinesClient.get_project_id(conn.assigns.pipeline_id) do
      {:ok, project_id} ->
        assign(conn, :pipeline_project_id, project_id)

      {:error, {:user, _}} ->
        RespCommon.respond({:error, {:not_found, "Not found"}}, conn) |> halt()

      error ->
        error |> RespCommon.respond(conn) |> halt()
    end
  end

  def authorize(conn, _opts), do: Common.authorize_project(conn, conn.assigns.pipeline_project_id)

  def respond(conn, _opts) do
    path = "/internal/v1/metrics/pipelines/" <> conn.assigns.pipeline_id
    Common.forward(conn, path, [], ["sort", "limit"])
  end
end
