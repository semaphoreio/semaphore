defmodule Rbac.GrpcServers.AnswersTest do
  @moduledoc """
  The answers as callers read them from the wire: status, text and fields.
  """

  use ExUnit.Case
  use Rbac.RepoCase

  import Rbac.Utils.Grpc, only: [grpc_error!: 2]
  import Support.Wire

  alias InternalApi.Projecthub
  alias InternalApi.User
  alias Rbac.Models.{ProjectAssignment, RoleAssignment}
  alias Rbac.Roles

  @invalid_uuid "Invalid uuid passed as an argument where uuid v4 was expected."

  # A release loads all modules at start, a test run only when they are used. The answers need
  # the names of the subject types, so without this a test depends on the ones before it.
  setup_all do
    Code.ensure_loaded!(InternalApi.RBAC.SubjectType)
    :ok
  end

  setup do
    names = fn request, _ ->
      %User.DescribeManyResponse{
        users: Enum.map(request.user_ids, &%User.User{id: &1, name: "name of #{&1}"})
      }
    end

    GrpcMock.stub(UserMock, :describe_many, names)

    {:ok, user: Ecto.UUID.generate(), org: Ecto.UUID.generate(), project: Ecto.UUID.generate()}
  end

  describe "who may do what" do
    test "every role gets its permissions, in their order", %{user: user, org: org} do
      for role <- Roles.list() do
        give(user, org, role)

        assert ask("ListUserPermissions", [{1, user}, {2, org}]) ==
                 [{1, user}, {2, org}] ++ permissions(role.permissions)
      end
    end

    test "in a project, a role gets only the permissions for projects", context do
      %{user: user, org: org, project: project} = context
      question = [{1, user}, {2, org}, {3, project}]

      for role <- [Roles.Owner.role(), Roles.Admin.role()] do
        give(user, org, role)
        allowed = Enum.filter(role.permissions, &String.starts_with?(&1, "project."))

        assert allowed != []
        assert ask("ListUserPermissions", question) == question ++ permissions(allowed)
      end
    end

    test "a member gets the permissions of a project only when assigned to it", context do
      %{user: user, org: org, project: project} = context
      question = [{1, user}, {2, org}, {3, project}]
      member = Roles.Member.role()
      give(user, org, member)

      assert ask("ListUserPermissions", question) == question

      {:ok, _} = ProjectAssignment.create(%{user_id: user, org_id: org, project_id: project})
      allowed = Enum.filter(member.permissions, &String.starts_with?(&1, "project."))

      assert ask("ListUserPermissions", question) == question ++ permissions(allowed)
      assert ask("ListAccessibleProjects", [{1, user}, {2, org}]) == [{1, project}]
    end

    test "a role in one organization gives nothing in another one", %{user: user, org: org} do
      give(user, org, Roles.Owner.role())
      other = Ecto.UUID.generate()

      assert ask("ListUserPermissions", [{1, user}, {2, other}]) == [{1, user}, {2, other}]
      assert ask("ListAccessibleOrgs", [{1, user}]) == [{1, org}]
      assert ask("ListAccessibleProjects", [{1, user}, {2, other}]) == []
    end

    test "a user without a role, or with a role that was taken away, gets nothing", context do
      %{user: user, org: org} = context
      give(user, org, Roles.Admin.role())
      assignment = string(2, string(2, user)) <> string(3, org)

      assert call("RetractRole", string(1, assignment) <> string(2, user)) ==
               %{status: "0", message: "", body: ""}

      assert ask("ListUserPermissions", [{1, user}, {2, org}]) == [{1, user}, {2, org}]
      assert ask("ListAccessibleOrgs", [{1, user}]) == []
      assert ask("ListAccessibleProjects", [{1, user}, {2, org}]) == []
    end

    test "nothing is answered for ids that are not UUIDs", %{user: user, org: org} do
      give(user, org, Roles.Owner.role())

      for {method, request} <- [
            {"ListUserPermissions", string(1, user)},
            {"ListUserPermissions", string(1, user) <> string(2, "' OR 1=1")},
            {"ListAccessibleOrgs", ""},
            {"ListAccessibleOrgs", string(1, String.slice(user, 0, 35))},
            {"ListAccessibleProjects", string(1, user) <> string(2, "x")},
            {"ListMembers", string(1, "x") <> string(4, "")},
            {"ListSubjects", string(1, "x")},
            {"CountMembers", ""},
            {"DescribeRole", string(2, "Owner")}
          ] do
        assert {method, call(method, request)} == {method, refused(3, @invalid_uuid)}
      end

      question = string(1, user) <> string(2, org) <> string(3, "x")

      assert call("ListUserPermissions", question) ==
               refused(3, "Project id x is not a valid UUID")
    end

    test "text that is not UTF-8 is not an id", %{org: org} do
      assert call("ListUserPermissions", string(1, <<0xE9>>) <> string(2, org)).status != "0"
    end
  end

  describe "changes of roles" do
    test "each type of subject is stored, and an unknown one is a user", %{org: org} do
      for {type, stored} <- [{0, "user"}, {1, "group"}, {2, "service_account"}, {9, "user"}] do
        subject = Ecto.UUID.generate()
        role = Roles.Member.role().id

        assignment =
          string(1, role) <> string(2, int(1, type) <> string(2, subject)) <> string(3, org)

        assert call("AssignRole", string(1, assignment) <> string(2, subject)).status == "0"

        assert %{role_id: ^role, subject_type: ^stored} =
                 RoleAssignment.get_by_user_and_org_id(subject, org)
      end
    end

    test "the reason for a refusal", %{user: user, org: org} do
      unknown = Ecto.UUID.generate()
      subject = string(2, string(2, user))

      for {method, assignment, answer} <- [
            {"AssignRole", nil, refused(3, "Role Assignment cannot be null")},
            {"AssignRole", string(3, org), refused(3, "Subject cannot be null")},
            {"AssignRole", subject, refused(3, @invalid_uuid)},
            {"AssignRole", string(1, unknown) <> subject <> string(3, org),
             refused(5, "Role with id #{unknown} not found")},
            {"RetractRole", nil, refused(3, "Role Assignment cannot be null")},
            {"RetractRole", string(1, unknown) <> subject <> string(3, org),
             refused(5, "Role with id #{unknown} not found")},
            {"RetractRole", string(1, Roles.Admin.role().id) <> subject <> string(3, org),
             refused(7, "User #{user} doesn't have access to the organization #{org}")}
          ] do
        request = if(assignment, do: string(1, assignment), else: "") <> string(2, user)
        assert {method, call(method, request)} == {method, answer}
      end

      assert call("DescribeRole", string(2, unknown)) ==
               refused(5, "Role with id #{unknown} not found")

      assert call("CountMembers", string(1, org)) ==
               refused(5, "Organization with id #{org} not found")
    end
  end

  describe "answers that need another service" do
    test "a member list has names, roles and the number of pages", %{user: user, org: org} do
      give(user, org, Roles.Member.role())
      give(Ecto.UUID.generate(), org, Roles.Member.role())

      page = string(4, int(1, 1) <> int(2, 1))
      answer = call("ListMembers", string(1, org) <> page)

      assert answer.status == "0"
      assert [{1, member}, {2, 2}] = fields(answer.body)
      assert [{1, subject}, {3, binding}] = fields(member)
      assert [{2, id}, {3, name}] = fields(subject)
      assert name == "name of #{id}"
      assert [{1, role}, {2, 1}, {3, _time}] = fields(binding)
      assert values(role, 2) == ["Member"]
      assert values(role, 6) == Roles.Member.role().permissions
    end

    test "names are empty when the users can't be read", %{user: user, org: org} do
      give(user, org, Roles.Owner.role())
      failing = fn _, _ -> grpc_error!(:unavailable, "down") end
      GrpcMock.stub(UserMock, :describe_many, failing)
      GrpcMock.stub(UserMock, :search_users, failing)

      assert ask("ListSubjects", [{1, org}, {2, user}]) == [{1, string(2, user)}]

      # nobody has the name that is asked for, when names can't be searched
      page = string(4, int(1, 1) <> int(2, 10))
      assert call("ListMembers", string(1, org) <> string(3, "n") <> page).body == ""
    end

    test "all pages of projects are read for an admin", %{user: user, org: org} do
      give(user, org, Roles.Admin.role())
      ids = Enum.map(1..201, &"project-#{&1}")

      GrpcMock.stub(ProjecthubMock, :list, fn request, _ ->
        assert request.metadata.org_id == org
        %{page: page, page_size: 100} = request.pagination

        projects =
          ids
          |> Enum.slice((page - 1) * 100, 100)
          |> Enum.map(&%Projecthub.Project{metadata: %Projecthub.Project.Metadata{id: &1}})

        %Projecthub.ListResponse{metadata: status(:OK), projects: projects}
      end)

      assert ask("ListAccessibleProjects", [{1, user}, {2, org}]) == Enum.map(ids, &{1, &1})
    end

    test "an admin gets an error, not an empty list, when projects can't be read", context do
      %{user: user, org: org} = context
      give(user, org, Roles.Admin.role())
      question = string(1, user) <> string(2, org)
      refused = refused(13, "Failed to retrieve projects for org #{org}")

      GrpcMock.stub(ProjecthubMock, :list, fn _, _ -> grpc_error!(:unavailable, "down") end)
      assert call("ListAccessibleProjects", question) == refused

      GrpcMock.stub(ProjecthubMock, :list, fn _, _ ->
        %Projecthub.ListResponse{metadata: status(:NOT_FOUND)}
      end)

      assert call("ListAccessibleProjects", question) == refused
    end
  end

  test "an exception, a method that isn't implemented, and the health check" do
    # A member list needs a page.
    assert %{status: "2", body: nil} = call("ListMembers", string(1, Ecto.UUID.generate()))
    assert call("ModifyRole", "") == refused(12, "Modify role is not implemented")

    assert call_path("/grpc.health.v1.Health/Check", "") ==
             %{status: "0", message: "", body: int(1, 1)}
  end

  defp ask(method, request) do
    answer = call(method, Enum.map_join(request, fn {field, value} -> string(field, value) end))
    assert {method, answer.status} == {method, "0"}
    fields(answer.body)
  end

  defp refused(status, message),
    do: %{status: "#{status}", message: URI.encode(message), body: nil}

  defp permissions(names), do: Enum.map(names, &{4, &1})

  defp give(user, org, role) do
    {:ok, _} = RoleAssignment.create_or_update(%{user_id: user, org_id: org, role_id: role.id})
  end

  defp status(code) do
    %Projecthub.ResponseMeta{status: %Projecthub.ResponseMeta.Status{code: code}}
  end
end
