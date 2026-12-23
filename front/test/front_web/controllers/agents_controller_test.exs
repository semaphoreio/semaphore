defmodule FrontWeb.AgentsControllerTest do
  use FrontWeb.ConnCase
  import Mock
  alias Support.Stubs.DB

  setup %{conn: conn} do
    Cacheman.clear(:front)

    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    user = DB.first(:users)
    organization = DB.first(:organizations)

    Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

    conn =
      conn
      |> put_req_header("x-semaphore-org-id", organization.id)
      |> put_req_header("x-semaphore-user-id", user.id)

    [conn: conn]
  end

  describe "GET index" do
    test "encodes pipeline names in the page config", %{conn: conn} do
      activity = %{
        waiting: %{
          items: [%{pipeline_name: "<b>x</b>"}]
        }
      }

      with_mock Front.ActivityMonitor, load: fn _, _ -> activity end do
        html = conn |> get("/agents") |> html_response(200)

        assert html =~
                 ~s|"pipeline_name":"\\u003Cb\\u003Ex\\u003C/b\\u003E"|

        refute html =~ "<b>x</b>"
      end
    end
  end
end
