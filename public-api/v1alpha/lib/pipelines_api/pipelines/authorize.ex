defmodule PipelinesAPI.Pipelines.Authorize do
  @moduledoc """
    Plugs that check authorization and if authorization fails stop remaining plugs in the pipeline
  """
  use Plug.Builder

  alias PipelinesAPI.Util.ToTuple
  alias PipelinesAPI.PipelinesClient
  alias PipelinesAPI.RBACClient
  alias LogTee, as: LT
  alias Plug.Conn
  alias PipelinesAPI.Util.Auth

  # A list covers one project: the given project_id, or the project of the workflow in wf_id.
  def scope_list_params(conn, opts) do
    params = Map.drop(conn.params, ["pipeline_id", "project_ids", "organization_id"])

    case params["project_id"] do
      project_id when is_binary(project_id) and project_id != "" ->
        %{conn | params: params}

      _ ->
        if Keyword.get(opts, :project_id_required, false),
          do: authorization_failed(conn, :user),
          else: %{conn | params: Map.delete(params, "project_id")}
    end
  end

  # A workflow is scheduled on project_id, so that project is the one authorized.
  def scope_schedule_params(conn, _opts), do: scope_list_params(conn, project_id_required: true)

  def authorize_read_list(conn, opts) do
    authorize_read(conn, opts)
  end

  def authorize_read(conn, opts) do
    authorize("project.view", conn, opts)
  end

  def authorize_create(conn, opts) do
    authorize("project.job.rerun", conn, opts)
  end

  def authorize_create_with_ppl_in_payload(conn, opts) do
    if has_pipeline_id_in_payload?(conn) do
      authorize_create(conn, opts)
    else
      conn
    end
  end

  def authorize_update(conn, opts) do
    authorize("project.job.stop", conn, opts)
  end

  defp has_pipeline_id_in_payload?(conn), do: conn.params["pipeline_id"]

  defp authorize(permission, conn, opts) do
    user_id = Conn.get_req_header(conn, "x-semaphore-user-id") |> Enum.at(0, "")
    org_id = Conn.get_req_header(conn, "x-semaphore-org-id") |> Enum.at(0, "")

    with {:ok, project_id} <- get_project_id(conn, org_id),
         ids <- collect_ids(user_id, org_id, project_id),
         {:ok, permissions} <- RBACClient.list_user_permissions(ids) do
      authorize_or_halt(permissions, permission, conn, opts)
    else
      {:error, {:internal, _}} = error ->
        LT.error(error, "Plug.Authorize")
        conn |> authorization_failed(:internal)

      error ->
        LT.error(error, "Plug.Authorize")
        conn |> authorization_failed(:user, opts)
    end
  end

  defp get_project_id(%{params: %{"pipeline_id" => ppl_id}}, org_id) do
    with {:ok, %{pipeline: pipeline}} <-
           PipelinesClient.describe(ppl_id, %{"detailed" => "false"}) do
      if pipeline.organization_id == org_id do
        {:ok, pipeline.project_id}
      else
        "User does not have access to this project" |> ToTuple.user_error()
      end
    end
  end

  defp get_project_id(conn = %{params: %{"project_id" => project_id}}, _org_id) do
    org_id = Conn.get_req_header(conn, "x-semaphore-org-id") |> Enum.at(0, "")

    case Auth.project_belongs_to_org(org_id, project_id) do
      :ok -> {:ok, project_id}
      error -> error
    end
  end

  defp get_project_id(_, _), do: {:ok, ""}

  defp collect_ids(user_id, org_id, project_id) do
    %{user_id: user_id, org_id: org_id, project_id: project_id}
  end

  defp authorize_or_halt(permissions, permission, conn, opts) do
    if Enum.member?(permissions, permission) do
      conn
    else
      conn |> authorization_failed(:user, opts)
    end
  end

  defp authorization_failed(conn, kind, opts \\ [])

  defp authorization_failed(conn, :user, opts) do
    # Some direct callers pass a string instead of plug keyword opts.
    message =
      if is_list(opts),
        do: Keyword.get(opts, :not_found_message, "Not Found"),
        else: "Not Found"

    conn |> resp(404, message) |> halt
  end

  defp authorization_failed(conn, :internal, _opts),
    do: conn |> resp(500, "Internal error") |> halt
end
