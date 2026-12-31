defmodule FrontWeb.FlakyTestsControllerTest do
  use FrontWeb.ConnCase

  alias Support.Stubs.DB

  setup %{conn: conn} do
    Cacheman.clear(:front)
    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    user_id = DB.first(:users).id
    org_id = DB.first(:organizations).id

    Support.Stubs.PermissionPatrol.allow_everything(org_id, user_id)
    Support.Stubs.Feature.enable_feature(org_id, "superjerry_tests")

    conn =
      conn
      |> put_req_header("x-semaphore-user-id", user_id)
      |> put_req_header("x-semaphore-org-id", org_id)

    [conn: conn, project: DB.first(:projects)]
  end

  for action <- ["flaky_details", "flaky_disruptions"] do
    describe "GET #{action}" do
      test "answers 400 when the service fails", %{conn: conn, project: project} do
        conn =
          get(
            conn,
            "/projects/#{project.name}/flaky_tests/#{unquote(action)}?test_id=unavailable"
          )

        assert %{"message" => "failed to fetch" <> _} = json_response(conn, 400)
      end
    end
  end
end
