defmodule FrontWeb.RouterTest do
  use FrontWeb.ConnCase

  setup %{conn: conn} do
    Support.Stubs.build_shared_factories()

    org_id = Support.Stubs.Organization.default_org_id()
    user_id = Support.Stubs.User.default_user_id()

    Support.Stubs.Billing.set_org_defaults(org_id)

    conn =
      conn
      |> put_req_header("x-semaphore-org-id", org_id)
      |> put_req_header("x-semaphore-user-id", user_id)

    [conn: conn]
  end

  describe "browser pipeline" do
    test "sets the secure browser headers", %{conn: conn} do
      conn = get(conn, "/billing/spending.csv")

      assert response(conn, 200)
      assert get_resp_header(conn, "x-frame-options") == ["SAMEORIGIN"]
      assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
      assert get_resp_header(conn, "cross-origin-resource-policy") == ["same-site"]
      assert get_resp_header(conn, "cross-origin-opener-policy") == ["same-origin"]
    end

    test "omits COEP outside prod, so the LiveReload iframe keeps working", %{conn: conn} do
      conn = get(conn, "/billing/spending.csv")

      assert response(conn, 200)
      assert get_resp_header(conn, "cross-origin-embedder-policy") == []
    end
  end
end
