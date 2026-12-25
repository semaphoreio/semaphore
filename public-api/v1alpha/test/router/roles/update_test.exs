defmodule Router.Roles.Update.Test do
  use ExUnit.Case

  import Support.Messages, only: [build: 2]

  alias InternalApi.RBAC

  @role_id "4e2f8a3c-6f5b-4b6e-9a51-0c5d6a7b8c9d"

  setup do
    on_exit(fn -> Support.Stubs.reset() end)

    Support.Stubs.reset()
    Support.Stubs.build_shared_factories()

    org = Support.Stubs.Organization.create_default()
    user = Support.Stubs.User.create_default()
    test = self()

    GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
      build(RBAC.ListUserPermissionsResponse,
        permissions: ["organization.custom_roles.manage", "organization.view"]
      )
    end)

    GrpcMock.stub(RBACMock, :list_existing_permissions, fn _, _ ->
      names = ["organization.view", "organization.delete", "project.view", "project.delete"]
      permissions = Enum.map(names, &build(RBAC.Permission, id: "id of #{&1}", name: &1))
      build(RBAC.ListExistingPermissionsResponse, permissions: permissions)
    end)

    GrpcMock.stub(RBACMock, :modify_role, fn request, _ ->
      send(test, {:modify_role, request})
      build(RBAC.ModifyRoleResponse, role: request.role)
    end)

    {:ok, org_id: org.id, user_id: user.id}
  end

  describe "PATCH /roles/:id - permission escalation guard" do
    test "a permission that the requester does not hold is refused, and nothing is written",
         ctx do
      current_role(1, ["organization.view"])

      for body <- [
            %{permissions: ["organization.delete"]},
            %{permissions: ["organization.view", "organization.delete"]},
            %{permissions: ["organization.delete"], scope: "org"}
          ] do
        assert update(body, ctx) ==
                 {400, ~s("cannot grant permissions you do not hold: organization.delete")}
      end

      refute_received {:modify_role, _}
    end

    test "without permissions in the request, the ones that the role has are checked", ctx do
      current_role(1, ["organization.view", "organization.delete"])

      for body <- [%{description: "x"}, %{permissions: nil}, %{}] do
        assert update(body, ctx) ==
                 {400, ~s("cannot grant permissions you do not hold: organization.delete")}
      end

      refute_received {:modify_role, _}
    end

    test "a project role can't become an org role with permissions the requester does not hold",
         ctx do
      current_role(2, ["organization.delete"])

      assert update(%{scope: "org"}, ctx) ==
               {400, ~s("cannot grant permissions you do not hold: organization.delete")}

      assert update(%{scope: "ORG"}, ctx) ==
               {400, ~S|"invalid scope: \"ORG\" (expected \"project\" or \"org\")"|}

      refute_received {:modify_role, _}
    end
  end

  test "PATCH /roles/:id - fields that are not in the request keep their value", ctx do
    current_role(1, ["organization.view"])

    assert {200, body} = update(%{description: "new text"}, ctx)

    assert %{"name" => "current", "description" => "new text", "scope" => "org"} =
             Poison.decode!(body)

    assert_received {:modify_role, modify}
    assert modify.requester_id == ctx.user_id
    assert modify.role.id == @role_id
    assert modify.role.org_id == ctx.org_id
    assert modify.role.name == "current"
    assert modify.role.scope in [1, :SCOPE_ORG]
    assert Enum.map(modify.role.rbac_permissions, & &1.id) == ["id of organization.view"]
  end

  defp current_role(scope, permissions) do
    role =
      build(RBAC.Role,
        id: @role_id,
        name: "current",
        description: "current text",
        scope: scope,
        rbac_permissions:
          Enum.map(permissions, &build(RBAC.Permission, id: "id of #{&1}", name: &1))
      )

    GrpcMock.stub(RBACMock, :describe_role, fn _, _ ->
      build(RBAC.DescribeRoleResponse, role: role)
    end)
  end

  defp update(body, ctx) do
    headers = [
      {"Content-type", "application/json"},
      {"x-semaphore-user-id", ctx.user_id},
      {"x-semaphore-org-id", ctx.org_id}
    ]

    {:ok, response} =
      HTTPoison.patch("localhost:4004/roles/" <> @role_id, Poison.encode!(body), headers)

    {response.status_code, response.body}
  end
end
