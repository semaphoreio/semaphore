defmodule FrontWeb.BillingController.IndexTest do
  use FrontWeb.ConnCase

  setup %{conn: conn} do
    Support.Stubs.build_shared_factories()

    org_id = Support.Stubs.Organization.default_org_id()
    user_id = Support.Stubs.User.default_user_id()

    Support.Stubs.Billing.set_org_defaults(org_id)
    Support.Stubs.PermissionPatrol.allow_everything(org_id, user_id)

    conn =
      conn
      |> put_req_header("x-semaphore-org-id", org_id)
      |> put_req_header("x-semaphore-user-id", user_id)

    post(conn, "/billing/budget.json", %{limit: "100", email: "<b>x</b>@example.com"})

    [conn: conn, org_id: org_id, user_id: user_id]
  end

  describe "GET /billing" do
    test "encodes the page config", %{conn: conn} do
      html = conn |> get("/billing") |> html_response(200)

      assert html =~ ~s|id="billing-app"|
      assert html =~ ~s|InjectedDataByBackend.JS = "billingDashboard"|
      assert html =~ ~s|"email":"\\u003Cb\\u003Ex\\u003C/b\\u003E@example.com"|
      refute html =~ "<b>x</b>@example.com"
    end

    test "renders the page config only together with the app", %{
      conn: conn,
      org_id: org_id,
      user_id: user_id
    } do
      Support.Stubs.PermissionPatrol.remove_all_permissions()
      Support.Stubs.PermissionPatrol.add_permissions(org_id, user_id, "organization.view")

      html = conn |> get("/billing") |> html_response(200)

      refute html =~ ~s|id="billing-app"|
      refute html =~ "billingDashboard"
      refute html =~ "BillingConfig"
    end
  end
end
