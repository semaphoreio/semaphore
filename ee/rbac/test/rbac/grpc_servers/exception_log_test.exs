defmodule Rbac.GrpcServers.ExceptionLogTest do
  @moduledoc "How many errors the log has after a call that isn't answered."

  use Rbac.RepoCase

  import ExUnit.CaptureLog
  import Mock
  import Support.Wire

  alias Rbac.Store.UserPermissions

  @unknown "2"
  @failed_precondition "9"

  setup do
    [user, org, project] = for _ <- 1..3, do: Ecto.UUID.generate()
    Support.Projects.insert(project_id: project)
    {:ok, in_org: [{1, user}, {2, org}], in_foreign_project: [{1, user}, {2, org}, {3, project}]}
  end

  test "none for a call that is refused", %{in_foreign_project: request} do
    assert errors_after(request) == {@failed_precondition, []}
  end

  test "one for an exception, with its text", %{in_org: request} do
    with_mock UserPermissions, [:passthrough], read_user_permissions: fn _ -> raise "boom" end do
      assert {@unknown, [error]} = errors_after(request)
      assert error =~ "** (RuntimeError) boom"
    end
  end

  test "one for an answer that can't be written", %{in_org: request} do
    with_mock UserPermissions, [:passthrough], read_user_permissions: fn _ -> <<255>> end do
      assert {_status, [error]} = errors_after(request)
      assert error =~ "invalid UTF-8"
    end
  end

  # The entries of the level error. One entry can have several lines. A consumer can write one at
  # any time, about an event of another test, and those don't count.
  defp errors_after(request) do
    request = Enum.map_join(request, fn {field, value} -> string(field, value) end)
    test = self()

    log =
      capture_log(fn ->
        send(test, {:status, call("ListUserPermissions", request).status})
        # the entry can come after the answer
        Process.sleep(200)
      end)

    assert_received {:status, status}

    {status,
     log
     |> String.split(~r/^(?=.*\[(?:error|warning|info|debug)\])/m)
     |> Enum.filter(&(&1 =~ "[error]"))
     |> Enum.reject(&(&1 =~ "Rbac.Services."))}
  end
end
