defmodule PipelinesAPI.Workflows.WfAuthorize.AuthorizeParams do
  @moduledoc false

  use Plug.Builder
  alias InternalApi.PlumberWF.WorkflowService
  alias InternalApi.PlumberWF.DescribeRequest
  alias Plug.Conn
  alias Util.Proto

  defp url(), do: System.get_env("PPL_GRPC_URL")
  defp opts(), do: [{:timeout, Application.get_env(:pipelines_api, :grpc_timeout)}]

  # Routes that act on the workflow in wf_id (describe, terminate, reschedule, troubleshoot)
  # pass `from_workflow: true` to use that workflow's project. On the list routes a
  # project_id names the project to list.
  def get_initial_ppl_id(conn, opts) do
    if resolve_from_workflow?(conn, opts) do
      describe_request = %{wf_id: conn.params["wf_id"]} |> DescribeRequest.new()
      {:ok, channel} = GRPC.Stub.connect(url())
      {:ok, describe_resp} = channel |> WorkflowService.Stub.describe(describe_request, opts())
      {:ok, %{status: %{code: code}, workflow: workflow}} = describe_resp |> Proto.to_map()

      process_response(code, workflow, conn)
    else
      conn
    end
  end

  defp resolve_from_workflow?(conn, opts) do
    Keyword.get(opts, :from_workflow, false) or not is_binary(conn.params["project_id"])
  end

  defp process_response(:OK, workflow, conn) do
    %{initial_ppl_id: initial_ppl_id} = workflow
    params = Map.put(conn.params, "pipeline_id", initial_ppl_id)

    conn
    |> Map.put(:params, params)
    |> Conn.assign(:audit_workflow, workflow)
  end

  defp process_response(:FAILED_PRECONDITION, _workflow, conn) do
    conn |> resp(404, "Not Found") |> halt
  end
end
