defmodule Rbac.Store.CachedRowsTest do
  @moduledoc """
  The rows with permissions and projects as the database has them. Two versions of this service
  read and write the same rows while a deploy is running.
  """

  use Rbac.RepoCase

  alias Rbac.RoleBindingIdentification, as: RBI
  alias Rbac.Store.{ProjectAccess, UserPermissions}

  setup do
    org = Ecto.UUID.generate()
    Support.Rbac.create_org_roles(org)
    Support.Rbac.create_project_roles(org)

    projects =
      for _ <- 1..40 do
        project = Ecto.UUID.generate()
        Support.Projects.insert(project_id: project, org_id: org)
        project
      end

    {:ok, user} = Support.Factories.RbacUser.insert(Ecto.UUID.generate(), "Žar", "zar@b.co")
    {:ok, org: org, projects: projects, user: user.id}
  end

  test "are written as text, with a fixed key", context do
    %{org: org, projects: [first | _] = projects, user: user} = context

    Support.Rbac.assign_org_role_by_name(org, user, "Member")
    for id <- projects, do: Support.Rbac.assign_project_role_by_name(org, user, id, "Reader")

    recalculate(user, org)

    rows = rows("user_permissions_key_value_store")
    assert map_size(rows) == 41
    assert names(rows["user:#{user}_org:#{org}_project:*"]) == permissions(user, org, nil)

    assert names(rows["user:#{user}_org:#{org}_project:#{first}"]) ==
             permissions(user, org, first)

    assert Map.keys(rows) |> Enum.all?(&String.starts_with?(&1, "user:#{user}_org:#{org}_"))

    assert [{key, value}] = Map.to_list(rows("project_access_key_value_store"))
    assert key == "user:#{user}_org:#{org}"
    assert value |> String.split(",") |> Enum.sort() == Enum.sort(projects)
  end

  test "of an older version are read", %{org: org, projects: [first, second | _], user: user} do
    insert("user_permissions_key_value_store", "user:#{user}_org:#{org}_project:*", "a.b,c-d_e")
    insert("user_permissions_key_value_store", "user:#{user}_org:#{org}_project:#{first}", "f")
    insert("project_access_key_value_store", "user:#{user}_org:#{org}", "#{second},#{first}")

    {:ok, in_org} = RBI.new(user_id: user, org_id: org)
    {:ok, in_project} = RBI.new(user_id: user, org_id: org, project_id: first)

    assert names(UserPermissions.read_user_permissions(in_org)) == ["a.b", "c-d_e"]
    assert names(UserPermissions.read_user_permissions(in_project)) == ["a.b", "c-d_e", "f"]
    assert ProjectAccess.get_list_of_projects(user, org) == [second, first]
  end

  defp recalculate(user, org) do
    for table <- ["user_permissions_key_value_store", "project_access_key_value_store"] do
      Rbac.Repo.query!("DELETE FROM #{table}")
    end

    {:ok, rbi} = RBI.new(user_id: user, org_id: org)
    :ok = UserPermissions.add_permissions(rbi)
    :ok = ProjectAccess.add_project_access(rbi)
  end

  defp permissions(user, org, project) do
    condition = if project, do: "b.project_id = '#{project}'", else: "b.project_id IS NULL"

    %{rows: rows} =
      Rbac.Repo.query!("""
      SELECT p.name
      FROM subject_role_bindings b
      JOIN role_permission_bindings r ON r.rbac_role_id = b.role_id
      JOIN permissions p ON p.id = r.permission_id
      WHERE b.subject_id = '#{user}' AND b.org_id = '#{org}' AND #{condition}
      """)

    rows |> List.flatten() |> Enum.sort()
  end

  defp names(text), do: text |> String.split(",", trim: true) |> Enum.sort()

  defp rows(table) do
    Map.new(Rbac.Repo.query!("SELECT key, value FROM #{table}").rows, &List.to_tuple/1)
  end

  defp insert(table, key, value) do
    Rbac.Repo.query!(
      "INSERT INTO #{table} (key, value, inserted_at, updated_at) VALUES ($1, $2, now(), now())",
      [key, value]
    )
  end
end
