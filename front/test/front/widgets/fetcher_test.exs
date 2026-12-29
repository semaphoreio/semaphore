defmodule Front.Widgets.FetcherTest do
  use Front.TestCase

  alias Front.Widgets.Fetcher
  alias InternalApi.RBAC.ListAccessibleProjectsResponse
  alias Support.Stubs
  alias Support.Stubs.DB

  @from ~D[2024-01-01]
  @to ~D[2024-01-31]

  @no_ratio %{date: [], values: [[]], names: ["Success Ratio"]}
  @no_duration %{date: [], values: [[], []], names: ["Max", "Avg"]}

  setup do
    Stubs.build_shared_factories()

    user = Stubs.User.default()
    org = Stubs.Organization.default()
    project = DB.first(:projects)
    other_project = Stubs.Project.create(org, user, name: "other-project")

    record(WorkflowMock, :list_keyset, &Stubs.Workflow.Grpc.list_keyset/2)
    record(WorkflowMock, :list, &Stubs.Workflow.Grpc.list/2)
    record(PipelineMock, :list_keyset, &Stubs.Pipeline.Grpc.list_keyset/2)
    record(PipelineMock, :list, &Stubs.Pipeline.Grpc.list/2)

    grant_access([project.id])

    ctx = %{
      org_id: org.id,
      user_id: user.id,
      page_token: "",
      direction: "",
      dashboard_id: "dashboard-id",
      widget_idx: 0,
      from: @from,
      to: @to
    }

    [user: user, org: org, project: project, other_project: other_project, ctx: ctx]
  end

  describe "widget that names a project the user can access" do
    test "lists its pipelines", %{ctx: ctx, project: project} do
      data = Fetcher.fetch("list_pipelines", %{"project_id" => project.id}, ctx)

      assert length(data.workflows) == 1
      assert_received {PipelineMock, :list_keyset, req}
      assert req.project_id == project.id
    end

    test "lists its workflows", %{ctx: ctx, project: project} do
      data = Fetcher.fetch("list_workflows", %{"project_id" => project.id}, ctx)

      assert length(data.workflows) == 1
      assert_received {WorkflowMock, :list_keyset, req}
      assert req.project_id == project.id
      assert req.organization_id == ctx.org_id
    end

    test "reads its pipelines for the charts and the paged lists", ctx do
      for type <- [:ratio_pipelines, :duration_pipelines, :list_pipelines] do
        fetch_paged(type, %{"project_id" => ctx.project.id}, ctx)

        assert_received {PipelineMock, :list, req}
        assert req.project_id == ctx.project.id
      end

      fetch_paged(:list_workflows, %{"project_id" => ctx.project.id}, ctx)

      assert_received {WorkflowMock, :list, req}
      assert req.project_ids == [ctx.project.id]
    end

    test "asks for the projects of the viewer in the current organization", ctx do
      test_pid = self()

      GrpcMock.stub(RBACMock, :list_accessible_projects, fn req, _ ->
        send(test_pid, {:accessible_projects, req})
        ListAccessibleProjectsResponse.new(project_ids: [ctx.project.id])
      end)

      filters = %{"project_id" => ctx.project.id}

      for type <- ["list_pipelines", "list_workflows"] do
        Fetcher.fetch(type, filters, ctx.ctx)
        assert_received {:accessible_projects, req}
        assert {req.org_id, req.user_id} == {ctx.org.id, ctx.user.id}
      end

      for type <- [:ratio_pipelines, :duration_pipelines, :list_pipelines, :list_workflows] do
        fetch_paged(type, filters, ctx)
        assert_received {:accessible_projects, req}
        assert {req.org_id, req.user_id} == {ctx.org.id, ctx.user.id}
      end
    end
  end

  describe "widget that names a project the user can't access" do
    test "is empty", ctx do
      assert_all_empty(%{"project_id" => ctx.other_project.id}, ctx)
    end

    test "is empty for a page of the list", ctx do
      for type <- ["list_pipelines", "list_workflows"], direction <- ["next", "previous"] do
        data =
          Fetcher.fetch(
            type,
            %{"project_id" => ctx.other_project.id},
            %{ctx.ctx | page_token: "token", direction: direction}
          )

        assert data.workflows == []
      end

      refute_data_requested()
    end

    test "is empty when the projects of the user can't be fetched", ctx do
      GrpcMock.stub(RBACMock, :list_accessible_projects, fn _, _ ->
        raise GRPC.RPCError, status: :unavailable, message: "rbac is down"
      end)

      assert_all_empty(%{"project_id" => ctx.project.id}, ctx)
      assert_all_empty(%{}, ctx)
    end
  end

  describe "widget that doesn't name a project" do
    test "lists the workflows of the projects the user can access", ctx do
      third_project = Stubs.Project.create(ctx.org, ctx.user, name: "third-project")
      grant_access([ctx.project.id, third_project.id])

      for filters <- [%{}, %{"project_id" => ""}] do
        Fetcher.fetch("list_workflows", filters, ctx.ctx)

        assert_received {WorkflowMock, :list_keyset, req}
        assert req.project_ids == [ctx.project.id, third_project.id]
        assert req.organization_id == ctx.org.id

        fetch_paged(:list_workflows, filters, ctx)

        assert_received {WorkflowMock, :list, req}
        assert req.project_ids == [ctx.project.id, third_project.id]
      end
    end

    test "is empty for the types that need a project", ctx do
      assert Fetcher.fetch("list_pipelines", %{}, ctx.ctx).workflows == []
      assert fetch_paged(:list_pipelines, %{}, ctx).pipelines == []
      assert fetch_paged(:ratio_pipelines, %{}, ctx) == @no_ratio
      assert fetch_paged(:duration_pipelines, %{}, ctx) == @no_duration

      refute_data_requested()
    end

    test "is empty when the user can't access any project", ctx do
      grant_access([])

      assert_all_empty(%{}, ctx)
    end
  end

  defp assert_all_empty(filters, ctx) do
    for type <- ["list_pipelines", "list_workflows"] do
      data = Fetcher.fetch(type, filters, ctx.ctx)

      assert data.workflows == []
      assert data.pagination == %{visible: false, newest: false, previous: nil, next: nil}
    end

    assert fetch_paged(:ratio_pipelines, filters, ctx) == @no_ratio
    assert fetch_paged(:duration_pipelines, filters, ctx) == @no_duration
    assert fetch_paged(:list_pipelines, filters, ctx).pipelines == []
    assert fetch_paged(:list_workflows, filters, ctx).workflows == []

    refute_data_requested()
  end

  defp refute_data_requested do
    refute_received {PipelineMock, _, _}
    refute_received {WorkflowMock, _, _}
  end

  defp fetch_paged(type, filters, ctx) do
    Fetcher.fetch(
      {type, {filters, "Widget"}},
      %{id: "dashboard-id"},
      0,
      ctx.user.id,
      ctx.org.id,
      1,
      10,
      @from,
      @to
    )
  end

  defp grant_access(project_ids) do
    GrpcMock.stub(RBACMock, :list_accessible_projects, fn _, _ ->
      ListAccessibleProjectsResponse.new(project_ids: project_ids)
    end)
  end

  defp record(mock, name, respond) do
    test_pid = self()

    GrpcMock.stub(mock, name, fn req, stream ->
      send(test_pid, {mock, name, req})
      respond.(req, stream)
    end)
  end
end
