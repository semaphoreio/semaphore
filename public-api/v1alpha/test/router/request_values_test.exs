defmodule Router.RequestValuesTest do
  @moduledoc """
  A value of the wrong type, or null where the message needs one, fails the request before it
  is sent. Otherwise the service would see an empty field and act on it.
  """

  use ExUnit.Case

  import Support.Messages, only: [build: 1, build: 2]

  alias InternalApi.{PlumberWF, RBAC, SelfHosted}

  setup do
    on_exit(fn -> Support.Stubs.reset() end)
    Support.Stubs.reset()
    Support.Stubs.build_shared_factories()

    org = Support.Stubs.Organization.create_default()
    user = Support.Stubs.User.create_default()
    project = Support.Stubs.Project.create(org, user)

    GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
      permissions = ["organization.custom_roles.manage" | Support.Stubs.all_permissions()]
      build(RBAC.ListUserPermissionsResponse, permissions: permissions)
    end)

    {:ok, org: org, user: user, project: project}
  end

  test "POST /workflows", ctx do
    count(WorkflowMock, :schedule, PlumberWF.ScheduleResponse)

    good = %{
      project_id: ctx.project.id,
      reference: "refs/heads/main",
      commit_sha: "abc",
      pipeline_file: ".semaphore/semaphore.yml"
    }

    for bad <- [
          %{commit_sha: 5},
          %{commit_sha: nil},
          %{commit_sha: true},
          %{commit_sha: ["abc"]},
          %{commit_sha: %{a: "b"}},
          %{pipeline_file: 1.5},
          %{pipeline_file: nil}
        ] do
      assert post("/workflows", Map.merge(good, bad), ctx) == {500, ~s("Internal error")}
    end

    refute_received :called
    post("/workflows", good, ctx)
    assert_received :called
  end

  test "POST /roles", ctx do
    count(RBACMock, :modify_role, RBAC.ModifyRoleResponse)

    for bad <- [%{name: 5}, %{name: %{}}, %{description: ["a"]}, %{description: true}] do
      body = Map.merge(%{name: "x", permissions: []}, bad)
      assert post("/roles", body, ctx) == {500, ~s("Internal error")}
    end

    refute_received :called
  end

  test "POST /self_hosted_agent_types", ctx do
    count(SelfHostedMock, :create, SelfHosted.CreateResponse)

    settings = &%{agent_name_settings: Map.merge(%{assignment_origin: "x"}, &1)}

    for {name, spec} <- [
          {5, %{}},
          {"s1-a", settings.(%{assignment_origin: "assignment_origin_agent", release_after: "5"})}
        ] do
      body = %{metadata: %{name: name}, spec: spec}
      assert post("/self_hosted_agent_types", body, ctx) == {500, ~s("Internal error")}
    end

    refute_received :called
  end

  defp count(mock, function, response) do
    test = self()

    GrpcMock.stub(mock, function, fn _, _ ->
      send(test, :called)
      build(response)
    end)
  end

  defp post(path, body, ctx) do
    headers = [
      {"Content-type", "application/json"},
      {"x-semaphore-user-id", ctx.user.id},
      {"x-semaphore-org-id", ctx.org.id}
    ]

    {:ok, response} = HTTPoison.post("localhost:4004" <> path, Poison.encode!(body), headers)
    {response.status_code, response.body}
  end
end
