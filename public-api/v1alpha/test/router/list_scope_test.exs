defmodule Router.ListScopeTest do
  use ExUnit.Case

  import Test.PipelinesClient, only: [url: 0, headers: 0]

  alias InternalApi.RBAC.ListUserPermissionsResponse

  setup do
    test_pid = self()

    org = Support.Stubs.Organization.create_default()
    user = Support.Stubs.User.create_default()
    project = Support.Stubs.Project.create(org, user)
    unpermitted_project = Support.Stubs.Project.create(org, user)
    other_org = Support.Stubs.Organization.create(name: "RT2", org_username: "rt2")
    other_org_project = Support.Stubs.Project.create(other_org, user)

    {wf, ppl} = workflow_with_pipeline(project, org.id, user.id)
    {other_org_wf, _} = workflow_with_pipeline(other_org_project, other_org.id, user.id)

    GrpcMock.stub(RBACMock, :list_user_permissions, fn req, _ ->
      send(test_pid, {:rbac_project, req.project_id})
      permissions = if req.project_id == project.id, do: ["project.view"], else: []
      ListUserPermissionsResponse.new(permissions: permissions)
    end)

    GrpcMock.stub(PipelineMock, :list, fn req, stream ->
      send(test_pid, {:list_request, req})
      Support.Stubs.Pipeline.Grpc.list(req, stream)
    end)

    GrpcMock.stub(WorkflowMock, :list, fn req, stream ->
      send(test_pid, {:list_request, req})
      Support.Stubs.Workflow.Grpc.list(req, stream)
    end)

    on_exit(fn ->
      Support.Stubs.Pipeline.Grpc.init()
      Support.Stubs.Workflow.Grpc.init()
    end)

    %{
      project: project,
      unpermitted_project: unpermitted_project,
      other_org: other_org,
      other_org_project: other_org_project,
      wf: wf,
      ppl: ppl,
      other_org_wf: other_org_wf
    }
  end

  describe "GET /pipelines" do
    test "authorizes the listed project", ctx do
      own_project_id = ctx.project.id

      for listed <- [ctx.unpermitted_project, ctx.other_org_project] do
        flush()
        params = %{project_id: listed.id, pipeline_id: ctx.ppl.id}

        assert {404, "Not Found"} = get("/pipelines", params)
        refute_received {:rbac_project, ^own_project_id}
        refute_received {:list_request, _}
      end
    end

    test "an empty project_id falls back to the wf_id authorization", ctx do
      params = %{project_id: "", wf_id: ctx.other_org_wf.id, pipeline_id: ctx.ppl.id}

      assert {404, "Not Found"} = get("/pipelines", params)
      refute_received {:list_request, _}
    end

    test "a wf_id list is authorized against the workflow's project", ctx do
      params = %{wf_id: ctx.wf.id, pipeline_id: Ecto.UUID.generate()}
      assert {200, _} = get("/pipelines", params)

      project_id = ctx.project.id
      wf_id = ctx.wf.id
      assert_received {:rbac_project, ^project_id}
      assert_received {:list_request, %{wf_id: ^wf_id}}
    end

    test "a wf_id filters within the authorized project_id", ctx do
      project_id = ctx.project.id
      wf_id = ctx.other_org_wf.id

      assert {200, _} = get("/pipelines", %{project_id: project_id, wf_id: wf_id})
      assert_received {:rbac_project, ^project_id}
      assert_received {:list_request, %{project_id: ^project_id, wf_id: ^wf_id}}
    end
  end

  describe "GET /workflows" do
    test "authorizes the listed project", ctx do
      own_project_id = ctx.project.id

      for listed <- [ctx.unpermitted_project, ctx.other_org_project] do
        flush()
        params = %{project_id: listed.id, pipeline_id: ctx.ppl.id}

        assert {404, "Not Found"} = get("/workflows", params)
        refute_received {:rbac_project, ^own_project_id}
        refute_received {:list_request, _}
      end
    end

    test "lists only the authorized project", ctx do
      project_id = ctx.project.id

      params = %{
        project_id: project_id,
        project_ids: [ctx.unpermitted_project.id, ctx.other_org_project.id],
        organization_id: ctx.other_org.id
      }

      assert {200, _} = get("/workflows", params)
      assert_received {:rbac_project, ^project_id}

      assert_received {:list_request,
                       %{project_id: ^project_id, project_ids: [], organization_id: ""}}
    end

    test "requires a project_id", ctx do
      for project_id <- [nil, ""] do
        params =
          %{
            wf_id: ctx.wf.id,
            project_id: project_id,
            project_ids: [ctx.other_org_project.id],
            organization_id: ctx.other_org.id
          }
          |> Enum.reject(fn {_, v} -> is_nil(v) end)
          |> Map.new()

        assert {404, "Not Found"} = get("/workflows", params)
        refute_received {:list_request, _}
      end
    end
  end

  describe "unknown query keys" do
    test "are dropped on either list", ctx do
      for path <- ["/pipelines", "/workflows"] do
        keys = for i <- 1..20, do: "unknown_#{System.unique_integer([:positive])}_#{i}"
        params = keys |> Map.new(&{&1, "x"}) |> Map.put("project_id", ctx.project.id)

        assert {200, _} = get(path, params)

        for key <- keys do
          assert_raise ArgumentError, fn -> String.to_existing_atom(key) end
        end
      end
    end
  end

  defp workflow_with_pipeline(project, org_id, user_id) do
    hook = %{id: UUID.uuid4(), project_id: project.id, branch_id: UUID.uuid4()}
    wf = Support.Stubs.Workflow.create(hook, user_id, organization_id: org_id)
    ppl = Support.Stubs.Pipeline.create_initial(wf)
    {wf, ppl}
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  defp get(path, params) do
    {:ok, response} =
      HTTPoison.get(url() <> path <> "?" <> Plug.Conn.Query.encode(params), headers())

    {response.status_code, response.body}
  end
end
