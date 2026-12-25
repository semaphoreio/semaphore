defmodule Router.Roles.Create.Test do
  use ExUnit.Case

  import Support.Messages, only: [build: 2]

  alias InternalApi.RBAC

  setup do
    on_exit(fn -> Support.Stubs.reset() end)

    Support.Stubs.reset()
    Support.Stubs.build_shared_factories()
    Support.Stubs.grant_all_permissions()

    org = Support.Stubs.Organization.create_default()
    user = Support.Stubs.User.create_default()

    {:ok,
     extra_args: %{
       "organization_id" => org.id,
       "requester_id" => user.id
     }}
  end

  describe "POST /roles - permission escalation guard" do
    test "rejects an org role with a permission the requester does not hold", ctx do
      GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
        InternalApi.RBAC.ListUserPermissionsResponse.new(
          permissions: ["organization.custom_roles.manage", "organization.people.manage"]
        )
      end)

      body = %{name: "danger", scope: "org", permissions: ["organization.delete"]}
      {:ok, resp} = create_role_request(body, ctx)

      assert resp.status_code == 400
      assert resp.body =~ "cannot grant permissions you do not hold"
    end
  end

  describe "POST /roles - what is written" do
    setup do
      test = self()

      GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
        build(RBAC.ListUserPermissionsResponse,
          permissions: ["organization.custom_roles.manage", "organization.view"]
        )
      end)

      GrpcMock.stub(RBACMock, :list_existing_permissions, fn request, _ ->
        send(test, {:list_existing_permissions, request})

        names = ["organization.view", "organization.delete", "project.view"]
        permissions = Enum.map(names, &build(RBAC.Permission, id: "id of #{&1}", name: &1))
        build(RBAC.ListExistingPermissionsResponse, permissions: permissions)
      end)

      GrpcMock.stub(RBACMock, :modify_role, fn request, _ ->
        send(test, {:modify_role, request})
        build(RBAC.ModifyRoleResponse, role: request.role)
      end)

      :ok
    end

    test "a refused role is not written", ctx do
      refused = [
        %{permissions: ["organization.delete"]},
        %{permissions: ["organization.view", "organization.delete"]},
        %{permissions: ["organization.delete"], scope: "org"},
        # Everything that isn't the project scope counts as the scope of the organization
        %{permissions: ["organization.delete"], scope: "ORG"},
        %{permissions: ["organization.delete"], scope: nil},
        %{permissions: ["organization.delete"], scope: 2}
      ]

      for body <- refused do
        {:ok, resp} = body |> Map.put(:name, "danger") |> create_role_request(ctx)

        assert {resp.status_code, resp.body} ==
                 {400, ~s("cannot grant permissions you do not hold: organization.delete")}
      end

      for permissions <- ["organization.delete", %{"organization.delete" => true}, 5] do
        {:ok, resp} = create_role_request(%{name: "danger", permissions: permissions}, ctx)
        assert {resp.status_code, resp.body} == {400, ~s("permissions must be a list")}
      end

      refute_received {:modify_role, _}
    end

    test "a role with permissions that the requester holds is written", ctx do
      body = %{name: "viewer", description: "d", scope: "org", permissions: ["organization.view"]}
      {:ok, resp} = create_role_request(body, ctx)

      assert resp.status_code == 200
      assert %{"name" => "viewer", "scope" => "org"} = Poison.decode!(resp.body)

      assert_received {:list_existing_permissions, existing}
      assert_received {:modify_role, modify}
      assert number(RBAC.Scope, existing.scope) == 1
      assert number(RBAC.Scope, modify.role.scope) == 1
      assert modify.requester_id == ctx.extra_args["requester_id"]
      assert modify.role.org_id == ctx.extra_args["organization_id"]
      assert [permission] = modify.role.rbac_permissions
      assert {permission.id, permission.name} == {"id of organization.view", "organization.view"}
    end

    test "a project role is written with the scope of a project", ctx do
      body = %{name: "viewer", scope: "project", permissions: ["project.view"]}
      {:ok, resp} = create_role_request(body, ctx)

      assert resp.status_code == 200
      assert %{"scope" => "project"} = Poison.decode!(resp.body)

      assert_received {:list_existing_permissions, existing}
      assert_received {:modify_role, modify}
      assert number(RBAC.Scope, existing.scope) == 2
      assert number(RBAC.Scope, modify.role.scope) == 2
    end
  end

  defp number(_enum, value) when is_integer(value), do: value
  defp number(enum, value), do: enum.value(value)

  defp url, do: "localhost:4004"

  defp headers(user_id, org_id),
    do: [
      {"Content-type", "application/json"},
      {"x-semaphore-user-id", user_id},
      {"x-semaphore-org-id", org_id}
    ]

  defp create_role_request(body, ctx) do
    HTTPoison.post(
      url() <> "/roles",
      Poison.encode!(body),
      headers(ctx.extra_args["requester_id"], ctx.extra_args["organization_id"])
    )
  end
end
