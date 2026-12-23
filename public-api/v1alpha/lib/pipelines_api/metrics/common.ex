defmodule PipelinesAPI.Metrics.Common do
  @moduledoc """
  Shared plugs for the job metrics routes (`/metrics/...`).

  Every route: the org feature `job_resource_metrics` must be on and the
  metrics service configured (else 404); the caller needs `project.view` on
  the project, which must belong to the caller's org (the job logs check:
  404 outside the org, 401 without the permission). Only then is the metrics
  service called, with the org from the request headers and the authorized
  project; caller parameters are passed on from a per-route allowlist only.
  """

  import Plug.Conn

  alias PipelinesAPI.{JobMetricsClient, ProjectClient, RBACClient}
  alias PipelinesAPI.Util.{Auth, RequestMetrics}
  alias LogTee, as: LT

  @feature :job_resource_metrics
  @permission "project.view"
  @uuid ~r/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

  def org_id(conn), do: conn |> get_req_header("x-semaphore-org-id") |> Enum.at(0, "")
  def user_id(conn), do: conn |> get_req_header("x-semaphore-user-id") |> Enum.at(0, "")

  def track_request_metrics(conn, _opts),
    do: RequestMetrics.track_request(conn, "job_metrics_api_request")

  @doc "404 unless the org has the feature and the metrics service is configured."
  def feature_enabled(conn, _opts) do
    org_id = org_id(conn)

    cond do
      org_id == "" or not JobMetricsClient.configured?() ->
        conn |> text(404, "Not found") |> halt()

      FeatureProvider.feature_enabled?(@feature, param: org_id) ->
        conn

      true ->
        conn |> text(404, "Job metrics are not enabled for your organization") |> halt()
    end
  end

  @doc "Halts unless the caller may view `project_id` in their org."
  def authorize_project(conn, project_id) do
    org_id = org_id(conn)

    with :ok <- Auth.project_belongs_to_org(org_id, project_id),
         {:ok, permissions} <-
           RBACClient.list_user_permissions(%{
             user_id: user_id(conn),
             org_id: org_id,
             project_id: project_id
           }) do
      if Enum.member?(permissions, @permission) do
        assign(conn, :metrics_project_id, project_id)
      else
        conn |> text(401, "Permission denied") |> halt()
      end
    else
      {:error, {:internal, _}} = error ->
        LT.error(error, "Metrics.authorize_project")
        conn |> text(500, "Internal error") |> halt()

      error ->
        LT.error(error, "Metrics.authorize_project")
        conn |> text(404, "Not found") |> halt()
    end
  end

  @doc """
  Resolves the `project` parameter (id or name, in the caller's org) and
  authorizes it.
  """
  def authorize_project_param(conn, _opts) do
    conn = fetch_query_params(conn)

    case Map.get(conn.query_params, "project", "") do
      "" ->
        # Not built yet (org scope): `scope=org` across the projects the caller can view
        # (RBAC ListAccessibleProjects, as the public job list does). The
        # metrics service already takes a list of project_id values.
        conn |> text(400, "project is required (id or name)") |> halt()

      project when is_binary(project) ->
        case resolve_project(project, org_id(conn)) do
          {:ok, project_id} -> authorize_project(conn, project_id)
          :not_found -> conn |> text(404, "Not found") |> halt()
          :error -> conn |> text(500, "Internal error") |> halt()
        end

      _ ->
        conn |> text(400, "project is required (id or name)") |> halt()
    end
  end

  defp resolve_project(project, org_id) do
    id = String.downcase(project)

    if Regex.match?(@uuid, id) do
      {:ok, id}
    else
      case ProjectClient.describe_by_name(project, org_id) do
        {:ok, %{metadata: %{id: id}}} when is_binary(id) and id != "" -> {:ok, id}
        {:error, {:internal, _}} -> :error
        _ -> :not_found
      end
    end
  end

  @doc """
  Calls the metrics service at `path` with the org, `extra` pairs and the
  allowed caller parameters, and sends its answer: 200/400/404/422 pass
  through, 503 (at capacity) is 429 with Retry-After, anything else 500.
  """
  # The body is the metrics service's JSON, sent as application/json.
  # sobelow_skip ["XSS.SendResp"]
  def forward(conn, path, extra, allowed) do
    conn = fetch_query_params(conn)

    passed =
      Enum.flat_map(allowed, fn key ->
        case Map.get(conn.query_params, key) do
          value when is_binary(value) and value != "" -> [{key, value}]
          _ -> []
        end
      end)

    query = [{"org_id", org_id(conn)} | extra] ++ passed

    case JobMetricsClient.get(path, query) do
      {:ok, 200, body, _} ->
        conn |> put_resp_content_type("application/json") |> send_resp(200, body)

      {:ok, status, body, _} when status in [400, 422] ->
        conn |> text(status, message(body, "Bad request"))

      {:ok, 404, _, _} ->
        conn |> text(404, "Not found")

      {:ok, 503, _, retry_after} ->
        conn
        |> put_resp_header("retry-after", retry_after)
        |> text(429, "Too many metrics queries right now, retry shortly")

      other ->
        LT.error(other, "Metrics.forward #{path}")
        conn |> text(500, "Internal error")
    end
  end

  defp message(body, default) do
    case Poison.decode(body) do
      {:ok, %{"message" => msg}} when is_binary(msg) -> msg
      _ -> default
    end
  end

  # Plain-text errors, as the job logs route answers them.
  # sobelow_skip ["XSS.SendResp"]
  defp text(conn, status, msg) do
    conn |> put_resp_content_type("text/plain") |> send_resp(status, msg)
  end
end
