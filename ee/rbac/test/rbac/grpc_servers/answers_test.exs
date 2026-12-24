defmodule Rbac.GrpcServers.AnswersTest do
  @moduledoc """
  The answers as callers read them from the wire: status, text and fields.
  """

  use Rbac.RepoCase

  import Support.Wire

  alias InternalApi.Projecthub
  alias Rbac.Repo.RbacRole

  @invalid_uuid "Invalid uuid passed as an argument where uuid v4 was expected."
  @okta "/InternalApi.Okta.Okta/"
  @groups "/InternalApi.Groups.Groups/"

  # A release loads all modules at start, a test run only when they are used. The answers need
  # the names of the subject types, so without this a test depends on the ones before it.
  setup_all do
    Code.ensure_loaded!(InternalApi.RBAC.SubjectType)
    :ok
  end

  setup do
    [user, org, project] = for _ <- 1..3, do: Ecto.UUID.generate()
    Support.Factories.RbacUser.insert(user, "Žar")
    Support.Projects.insert(project_id: project, org_id: org)
    Support.Rbac.create_org_roles(org)
    Support.Rbac.create_project_roles(org)
    {:ok, user: user, org: org, project: project}
  end

  describe "who may do what" do
    test "permissions are answered in the order in which they are stored", context do
      %{user: user, org: org, project: project} = context
      in_org = [{1, user}, {2, org}]
      in_project = in_org ++ [{3, project}]

      assert ask("ListUserPermissions", in_org) == in_org
      assert ask("ListUserPermissions", in_project) == in_project

      Support.Rbac.assign_org_role_by_name(org, user, "Admin")
      Support.Rbac.assign_project_role_by_name(org, user, project, "Contributor")

      stored_for_org = stored("user:#{user}_org:#{org}_project:*")
      stored_for_project = stored("user:#{user}_org:#{org}_project:#{project}")
      assert length(stored_for_org) == 2 and length(stored_for_project) == 4

      assert ask("ListUserPermissions", in_org) == in_org ++ permissions(stored_for_org)

      assert ask("ListUserPermissions", in_project) ==
               in_project ++ permissions(stored_for_project ++ stored_for_org)
    end

    test "organizations and projects", %{user: user, org: org, project: project} do
      assert ask("ListAccessibleOrgs", [{1, user}]) == []
      assert ask("ListAccessibleProjects", [{1, user}, {2, org}]) == []

      Support.Rbac.assign_org_role_by_name(org, user, "Member")
      Support.Rbac.assign_project_role_by_name(org, user, project, "Reader")

      assert ask("ListAccessibleOrgs", [{1, user}]) == [{1, org}]
      assert ask("ListAccessibleProjects", [{1, user}, {2, org}]) == [{1, project}]
    end

    test "nothing is answered for ids that are not UUIDs", %{user: user, org: org} do
      for {method, request} <- [
            {"ListUserPermissions", string(1, user)},
            {"ListUserPermissions", string(1, user) <> string(2, "' OR 1=1")},
            {"ListUserPermissions", string(1, user) <> string(2, org) <> string(3, "x")},
            {"ListAccessibleOrgs", ""},
            {"ListAccessibleOrgs", string(1, String.slice(user, 0, 35))},
            {"ListAccessibleProjects", string(1, user) <> string(2, "x")},
            {"ListMembers", string(1, "x")},
            {"ListSubjects", string(1, "x")},
            {"ListRoles", string(1, "x")},
            {"CountMembers", ""},
            {"DescribeRole", string(2, "Owner")}
          ] do
        assert {method, call(method, request)} == {method, refused(3, @invalid_uuid)}
      end
    end

    test "text that is not UTF-8 is not an id", %{org: org} do
      assert call("ListUserPermissions", string(1, <<0xE9>>) <> string(2, org)).status != "0"
    end
  end

  describe "roles and members" do
    test "every field of a role", %{org: org} do
      {:ok, role} = RbacRole.get_role_by_name("Admin", "org_scope", org)
      answer = call("DescribeRole", string(1, org) <> string(2, role.id))

      assert %{status: "0", message: ""} = answer
      assert [{1, message}] = fields(answer.body)
      assert [{1, id}, {2, "Admin"}, {3, ^org}, {4, 1}, {5, description} | _] = fields(message)
      assert {id, description} == {role.id, role.description}

      names = values(message, 6)
      assert Enum.sort(names) == ["organization.general_settings.manage", "organization.view"]

      for {name, permission} <- Enum.zip(names, values(message, 7)) do
        assert [{1, _id}, {2, ^name}, {4, 1}] = fields(permission)
      end
    end

    test "a member list has names, roles and the number of pages", %{user: user, org: org} do
      Support.Rbac.assign_org_role_by_name(org, user, "Admin")
      Support.Rbac.assign_org_role_by_name(org, user, "Member", :okta)

      answer = call("ListMembers", string(1, org) <> string(4, int(1, 0) <> int(2, 10)))

      assert answer.status == "0"
      assert [{1, member}, {2, 1}] = fields(answer.body)
      assert [{1, subject}, {3, first}, {3, second}] = fields(member)
      assert fields(subject) == [{2, user}, {3, "Žar"}]

      for {binding, name, source} <- [{first, "Admin", 1}, {second, "Member", 5}] do
        assert [{1, role}, {2, ^source}, {3, time}] = fields(binding)
        assert values(role, 2) == [name]
        assert [{1, seconds}] = fields(time)
        assert abs(System.os_time(:second) - seconds) < 60
      end
    end

    test "each type of member can be asked for, and an unknown one is an error", context do
      %{user: user, org: org} = context
      {:ok, group} = Support.Factories.Group.insert(org_id: org, name: "g")
      Support.Rbac.assign_org_role_by_name(org, user, "Member")
      Support.Rbac.assign_org_role_by_name(org, group.id, "Member")

      for {type, expected} <- [
            {0, [{2, user}, {3, "Žar"}]},
            {1, [{1, 1}, {2, group.id}, {3, "g"}]}
          ] do
        answer = call("ListMembers", string(1, org) <> int(6, type))
        assert [member] = values(answer.body, 1)
        assert [subject] = values(member, 1)
        assert {type, fields(subject)} == {type, expected}
      end

      assert %{status: "0", body: ""} = call("ListMembers", string(1, org) <> int(6, 2))
      assert %{status: "2", body: nil} = call("ListMembers", string(1, org) <> int(6, 9))
    end

    test "the reason for a refusal", %{user: user, org: org, project: project} do
      unknown = Ecto.UUID.generate()
      other_org = Ecto.UUID.generate()
      {:ok, member} = RbacRole.get_role_by_name("Member", "org_scope", org)
      {:ok, reader} = RbacRole.get_role_by_name("Reader", "project_scope", org)
      subject = string(2, string(2, user))

      GrpcMock.stub(ProjecthubMock, :describe, fn _, _ ->
        %Projecthub.DescribeResponse{metadata: Support.Factories.response_meta(:NOT_FOUND)}
      end)

      for {assignment, answer} <- [
            {string(1, unknown) <> subject <> string(3, org),
             refused(9, "Role with id #{unknown} does not exist.")},
            {string(1, member.id) <> subject <> string(3, org), refused(7, "User unauthorized")},
            {string(1, member.id) <> subject <> string(3, other_org),
             refused(
               9,
               "Role you are trying to assign must belong to the org given in the request."
             )},
            {string(1, member.id) <> subject <> string(3, org) <> string(4, project),
             refused(
               9,
               "You are trying to assign an org level role, but supplied a project_id with request."
             )},
            {string(1, reader.id) <> subject <> string(3, org) <> string(4, unknown),
             refused(9, "Project does not exist #{unknown}")}
          ] do
        request = string(1, assignment) <> string(2, user)
        assert call("AssignRole", request) == answer
      end

      assert call("DescribeRole", string(1, org) <> string(2, unknown)) ==
               refused(5, "Role with id #{unknown} not found")

      assert call("CountMembers", string(1, org)) ==
               refused(5, "Organization not found for id #{org}")
    end
  end

  describe "sign-in integrations" do
    test "every field, also of columns that are empty", %{org: org} do
      {:ok, integration} =
        Support.Factories.OktaIntegration.insert(org_id: org, session_expiration_minutes: 300)

      answer = call_path(@okta <> "List", string(1, org))

      assert answer.status == "0"
      assert [{1, message}] = fields(answer.body)
      created = int(1, DateTime.to_unix(integration.inserted_at))

      assert fields(message) == [
               {1, integration.id},
               {2, org},
               {3, integration.creator_id},
               {4, created},
               {5, created},
               {7, integration.saml_issuer},
               {8, integration.sso_url},
               {10, 300}
             ]
    end

    test "group and role mappings", %{org: org} do
      {:ok, role} = RbacRole.get_role_by_name("Member", "org_scope", org)
      assert %{status: "0", body: ""} = call_path(@okta <> "DescribeMapping", string(1, org))

      groups =
        for name <- ["b", "a", "Žar"], do: string(1, Ecto.UUID.generate()) <> string(2, name)

      roles = for name <- ["admins", "all"], do: string(1, role.id) <> string(2, name)

      request =
        string(1, org) <>
          string(2, role.id) <>
          Enum.map_join(groups, &string(3, &1)) <> Enum.map_join(roles, &string(4, &1))

      assert %{status: "0", body: ""} = call_path(@okta <> "SetUpMapping", request)

      answer = call_path(@okta <> "DescribeMapping", string(1, org))

      assert fields(answer.body) ==
               [{1, role.id}] ++ Enum.map(groups, &{2, &1}) ++ Enum.map(roles, &{3, &1})
    end

    test "the reason for a refusal", %{user: user, org: org} do
      unknown = Ecto.UUID.generate()
      set_up = string(2, org) <> string(3, user) <> string(4, "garbage") <> string(5, "i")

      assert call_path(@okta <> "SetUp", set_up) == refused(7, "User unauthorized")

      Support.Factories.Permission.insert(name: "organization.okta.manage", scope_id: org_scope())
      permission = Rbac.Repo.Permission.get_permission_id("organization.okta.manage")
      {:ok, role} = RbacRole.get_role_by_name("Owner", "org_scope", org)

      Support.Factories.RolePermissionBinding.insert(
        rbac_role_id: role.id,
        permission_id: permission
      )

      Support.Rbac.assign_org_role_by_name(org, user, "Owner")

      assert call_path(@okta <> "SetUp", set_up) ==
               refused(9, "SAML certificate is not valid.")

      assert call_path(@okta <> "GenerateScimToken", string(1, unknown)) ==
               refused(5, "Okta integration with ID=#{unknown} not found")

      assert call_path(@okta <> "Destroy", string(1, unknown) <> string(2, user)) ==
               refused(5, "Integration does not exist")
    end
  end

  describe "groups" do
    test "every field, and the reason for a refusal", %{user: user, org: org} do
      {:ok, group} = Support.Factories.Group.insert(org_id: org, name: "g", description: "d")
      Support.Factories.UserGroupBinding.insert(group_id: group.id, user_id: user)

      answer = call_path(@groups <> "ListGroups", string(1, org))
      assert answer.status == "0"
      assert [{1, message}] = fields(answer.body)
      assert fields(message) == [{1, group.id}, {2, "g"}, {3, "d"}, {4, user}]

      new = string(1, string(2, "n") <> string(3, "d")) <> string(2, org) <> string(3, user)

      for {method, request, answer} <- [
            {"CreateGroup", new, refused(7, "User unauthorized")},
            {"ModifyGroup", "", refused(3, "Required group information not provided")},
            {"DestroyGroup", string(1, org) <> string(2, user),
             refused(5, "The group you are trying to destroy does not exist")}
          ] do
        assert {method, call_path(@groups <> method, request)} == {method, answer}
      end
    end
  end

  test "an exception and the health check" do
    # An assignment without a subject isn't expected by the code.
    assert %{status: "2", body: nil} = call("AssignRole", "")

    assert call_path("/grpc.health.v1.Health/Check", "") ==
             %{status: "0", message: "", body: int(1, 1)}
  end

  defp org_scope, do: Rbac.Repo.Scope.get_scope_by_name("org_scope").id

  defp stored(key) do
    {:ok, value} = Rbac.Store.Postgres.get("UserPermissionsKeyValueStore", key)
    String.split(value, ",")
  end

  defp ask(method, request) do
    answer = call(method, Enum.map_join(request, fn {field, value} -> string(field, value) end))
    assert {method, answer.status} == {method, "0"}
    fields(answer.body)
  end

  defp refused(status, message),
    do: %{status: "#{status}", message: URI.encode(message), body: nil}

  defp permissions(names), do: Enum.map(names, &{4, &1})
end
