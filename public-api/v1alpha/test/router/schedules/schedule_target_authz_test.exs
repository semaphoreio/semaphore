defmodule Router.Schedules.ScheduleTargetAuthzTest do
  use ExUnit.Case

  import Test.PipelinesClient, only: [url: 0, headers: 0]

  alias InternalApi.RBAC.ListUserPermissionsResponse
  alias Support.Stubs.DB

  @permissions [
    "project.scheduler.view",
    "project.scheduler.manage",
    "project.scheduler.run_manually"
  ]

  setup do
    test_pid = self()

    org = Support.Stubs.Organization.create_default()
    user = Support.Stubs.User.create_default()
    own_project = Support.Stubs.Project.create(org, user, name: "own-#{UUID.uuid4()}")
    hidden_project = Support.Stubs.Project.create(org, user, name: "hidden-#{UUID.uuid4()}")
    other_org = Support.Stubs.Organization.create(name: "RT2", org_username: "rt2")
    other_project = Support.Stubs.Project.create(other_org, user, name: "other-#{UUID.uuid4()}")

    GrpcMock.stub(RBACMock, :list_user_permissions, fn req, _ ->
      permissions = if req.project_id == own_project.id, do: @permissions, else: []
      ListUserPermissionsResponse.new(permissions: permissions)
    end)

    GrpcMock.stub(SchedulerMock, :apply, fn req, stream ->
      send(test_pid, :applied)
      Support.Stubs.Scheduler.Grpc.apply(req, stream)
    end)

    on_exit(fn -> Support.Stubs.Scheduler.Grpc.init() end)

    %{
      own_project: own_project,
      hidden_project: hidden_project,
      own: Support.Stubs.Scheduler.create(own_project.id, user.id),
      hidden: Support.Stubs.Scheduler.create(hidden_project.id, user.id),
      other: Support.Stubs.Scheduler.create(other_project.id, user.id)
    }
  end

  describe "routes with a schedule in the path authorize that schedule's project" do
    test "another org's schedule", ctx do
      definition = "apiVersion: v1.0\nkind: Periodic\nspec:\n  project: #{ctx.own_project.name}\n"

      for params <- [%{project_name: ctx.own_project.name}, %{yml_definition: definition}] do
        assert_refused("/schedules", ctx.other, params)
      end
    end

    test "a schedule of a no-role project in the same org", ctx do
      assert_refused("/tasks", ctx.hidden, %{project_name: ctx.own_project.name})
    end

    test "the caller's own schedule", ctx do
      for params <- [%{}, %{project_name: ctx.own_project.name}] do
        assert {200, _} = request(:get, "/schedules/#{ctx.own.id}", params)
        assert {200, _} = request(:post, "/schedules/#{ctx.own.id}/run_now", run_now(params))
      end

      assert [_, _] = DB.find_all_by(:triggers, :periodic_id, ctx.own.id)
      assert {200, _} = request(:delete, "/schedules/#{ctx.own.id}", %{})
      assert DB.find(:schedulers, ctx.own.id) == nil
    end
  end

  describe "apply authorizes the project the definition names" do
    test "a definition must name the project of the schedule it updates", ctx do
      body = %{yml_definition: definition(ctx.own_project.name, ctx.other.id)}

      assert {404, "Not Found"} = request(:post, "/schedules", body)
      refute_received :applied
    end

    test "only the definition decides the project", ctx do
      body = %{
        yml_definition: definition(ctx.hidden_project.name, nil),
        project_name: ctx.own_project.name,
        periodic_id: ctx.own.id
      }

      assert {404, "Not Found"} = request(:post, "/schedules", body)
      refute_received :applied
    end

    test "the caller's own project, for a new and an existing schedule", ctx do
      for periodic_id <- [nil, ctx.own.id, UUID.uuid4()] do
        body = %{yml_definition: definition(ctx.own_project.name, periodic_id)}

        assert {200, _} = request(:post, "/schedules", body)
        assert_received :applied
      end
    end
  end

  defp assert_refused(path, periodic, params) do
    assert {404, "Not Found"} = request(:get, "#{path}/#{periodic.id}", params)
    assert {404, "Not Found"} = request(:post, "#{path}/#{periodic.id}/run_now", run_now(params))
    assert {404, "Not Found"} = request(:delete, "#{path}/#{periodic.id}", params)

    assert DB.find(:schedulers, periodic.id) != nil
    assert DB.find_all_by(:triggers, :periodic_id, periodic.id) == []
  end

  defp run_now(params), do: Map.put(params, :reference, %{type: "BRANCH", name: "master"})

  defp definition(project_name, periodic_id) do
    id = if periodic_id, do: "  id: #{periodic_id}\n", else: ""

    "apiVersion: v1.0\nkind: Periodic\nmetadata:\n  name: nightly\n" <>
      id <>
      "spec:\n  project: #{project_name}\n  branch: master\n  at: \"0 3 * * *\"\n" <>
      "  pipeline_file: .semaphore/semaphore.yml\n"
  end

  defp request(:get, path, params) do
    {:ok, response} = HTTPoison.get(url() <> path <> "?" <> query(params), headers())
    {response.status_code, response.body}
  end

  defp request(:delete, path, params) do
    {:ok, response} = HTTPoison.delete(url() <> path <> "?" <> query(params), headers())
    {response.status_code, response.body}
  end

  defp request(:post, path, body) do
    {:ok, response} = HTTPoison.post(url() <> path, Poison.encode!(body), headers())
    {response.status_code, response.body}
  end

  defp query(params), do: Plug.Conn.Query.encode(params)
end
