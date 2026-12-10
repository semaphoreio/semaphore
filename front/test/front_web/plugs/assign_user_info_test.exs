defmodule FrontWeb.Plug.AssignUserInfoTest do
  use FrontWeb.ConnCase

  import Mock
  alias FrontWeb.Plug.AssignUserInfo

  test "an empty user id assigns no user and makes no user lookup", %{conn: conn} do
    with_mock Front.Models.User, [:passthrough], find: fn _, _, _ -> nil end do
      conn =
        conn
        |> Plug.Conn.put_req_header("x-semaphore-user-id", "")
        |> Plug.Conn.put_req_header("x-semaphore-user-anonymous", "true")
        |> AssignUserInfo.call([])

      assert conn.assigns.user_id == nil
      assert conn.assigns.anonymous == true
      assert conn.assigns.user_created_at == nil
      assert_not_called(Front.Models.User.find(:_, :_, :_))
    end
  end

  test "no user id header assigns no user and makes no user lookup", %{conn: conn} do
    with_mock Front.Models.User, [:passthrough], find: fn _, _, _ -> nil end do
      conn = AssignUserInfo.call(conn, [])

      assert conn.assigns.user_id == nil
      assert conn.assigns.anonymous == false
      assert_not_called(Front.Models.User.find(:_, :_, :_))
    end
  end

  test "a user id assigns the user and its creation time", %{conn: conn} do
    user_id = Ecto.UUID.generate()
    created_at = "2023-11-14T22:13:20Z"

    with_mock Front.Models.User, [:passthrough],
      find: fn _, _, _ -> %Front.Models.User{id: user_id, created_at: created_at} end do
      conn =
        conn
        |> Plug.Conn.put_req_header("x-semaphore-user-id", user_id)
        |> Plug.Conn.put_req_header("x-semaphore-user-anonymous", "false")
        |> AssignUserInfo.call([])

      assert conn.assigns.user_id == user_id
      assert conn.assigns.anonymous == false
      assert conn.assigns.user_created_at == created_at
      assert_called_exactly(Front.Models.User.find(user_id, nil, [:created_at]), 1)
    end
  end
end
