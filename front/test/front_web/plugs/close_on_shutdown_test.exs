defmodule FrontWeb.Plugs.CloseOnShutdownTest do
  use FrontWeb.ConnCase, async: false

  alias FrontWeb.Plugs.CloseOnShutdown

  setup do
    on_exit(&CloseOnShutdown.deactivate/0)
  end

  test "leaves responses alone while the application is running", %{conn: conn} do
    conn = get(conn, "/is_alive")

    assert response(conn, 200)
    assert get_resp_header(conn, "connection") == []
  end

  test "asks clients to close their connection once the application is stopping", %{conn: conn} do
    state = make_ref()
    assert Front.Application.prep_stop(state) == state

    conn = get(conn, "/is_alive")

    assert response(conn, 200)
    assert get_resp_header(conn, "connection") == ["close"]
  end
end
