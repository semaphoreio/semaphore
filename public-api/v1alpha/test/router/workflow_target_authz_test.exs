defmodule Router.WorkflowTargetAuthzTest do
  use ExUnit.Case

  import Test.PipelinesClient, only: [url: 0, headers: 0]

  alias InternalApi.RBAC.ListUserPermissionsResponse

  setup do
    test_pid = self()

    org = Support.Stubs.Organization.create_default()
    user = Support.Stubs.User.create_default()
    own_project = Support.Stubs.Project.create(org, user)
    hidden_project = Support.Stubs.Project.create(org, user)
    other_org = Support.Stubs.Organization.create(name: "RT2", org_username: "rt2")
    other_project = Support.Stubs.Project.create(other_org, user)

    own_wf = workflow(own_project, org.id, user.id)
    hidden_wf = workflow(hidden_project, org.id, user.id)
    other_wf = workflow(other_project, other_org.id, user.id)

    GrpcMock.stub(RBACMock, :list_user_permissions, fn req, _ ->
      send(test_pid, {:rbac_project, req.project_id})

      permissions =
        if req.project_id == own_project.id,
          do: ["project.view", "project.job.stop", "project.job.rerun"],
          else: []

      ListUserPermissionsResponse.new(permissions: permissions)
    end)

    GrpcMock.stub(WorkflowMock, :terminate, fn req, _ ->
      send(test_pid, {:terminated, req.wf_id})

      InternalApi.PlumberWF.TerminateResponse.new(
        status: InternalApi.Status.new(code: Google.Rpc.Code.value(:OK), message: "ok")
      )
    end)

    on_exit(fn -> Support.Stubs.Workflow.Grpc.init() end)

    %{own_project: own_project, own_wf: own_wf, hidden_wf: hidden_wf, other_wf: other_wf}
  end

  describe "workflow routes authorize the workflow's own project" do
    test "GET /workflows/:wf_id of another org", ctx do
      assert {404, "Not Found"} =
               get("/workflows/#{ctx.other_wf.id}", project_id: ctx.own_project.id)
    end

    test "GET /workflows/:wf_id of a no-role project in the same org", ctx do
      assert {404, "Not Found"} =
               get("/workflows/#{ctx.hidden_wf.id}", project_id: ctx.own_project.id)
    end

    test "POST /workflows/:wf_id/terminate of another org", ctx do
      assert {404, "Not Found"} =
               post("/workflows/#{ctx.other_wf.id}/terminate", project_id: ctx.own_project.id)

      refute_received {:terminated, _}
    end

    test "POST /workflows/:wf_id/terminate of a no-role project in the same org", ctx do
      assert {404, "Not Found"} =
               post("/workflows/#{ctx.hidden_wf.id}/terminate", project_id: ctx.own_project.id)

      refute_received {:terminated, _}
    end
  end

  describe "the caller's own workflow still works" do
    test "GET /workflows/:wf_id with and without project_id", ctx do
      assert {200, _} = get("/workflows/#{ctx.own_wf.id}", project_id: ctx.own_project.id)
      assert {200, _} = get("/workflows/#{ctx.own_wf.id}", [])
    end

    test "POST /workflows/:wf_id/terminate", ctx do
      own_wf_id = ctx.own_wf.id
      assert {200, _} = post("/workflows/#{own_wf_id}/terminate", project_id: ctx.own_project.id)
      assert_received {:terminated, ^own_wf_id}
    end
  end

  defp workflow(project, org_id, user_id) do
    hook = %{id: UUID.uuid4(), project_id: project.id, branch_id: UUID.uuid4()}
    wf = Support.Stubs.Workflow.create(hook, user_id, organization_id: org_id)
    _ = Support.Stubs.Pipeline.create_initial(wf)
    wf
  end

  defp get(path, params) do
    {:ok, response} = HTTPoison.get(full(path, params), headers())
    {response.status_code, response.body}
  end

  defp post(path, params) do
    {:ok, response} = HTTPoison.post(full(path, params), "{}", headers())
    {response.status_code, response.body}
  end

  defp full(path, params), do: url() <> path <> "?" <> Plug.Conn.Query.encode(params)
end
