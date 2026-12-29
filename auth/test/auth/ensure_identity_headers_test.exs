defmodule Auth.EnsureIdentityHeadersTest do
  use ExUnit.Case

  import Plug.Test
  import Plug.Conn

  describe "org-scoped responses" do
    test "an allowed anonymous response carries an empty user id" do
      headers = call(fn conn -> conn |> org_headers() |> send_resp(200, "") end)

      assert headers["x-semaphore-user-id"] == ""
      assert headers["x-semaphore-user-anonymous"] == "true"
    end

    test "an explicit anonymous marker is kept, and the user id is filled in" do
      headers =
        call(fn conn ->
          conn
          |> org_headers()
          |> put_resp_header("x-semaphore-user-anonymous", "true")
          |> send_resp(200, "")
        end)

      assert headers["x-semaphore-user-id"] == ""
      assert headers["x-semaphore-user-anonymous"] == "true"
    end

    test "an authenticated response is left as it is" do
      headers =
        call(fn conn ->
          conn
          |> org_headers()
          |> put_resp_header("x-semaphore-user-anonymous", "false")
          |> put_resp_header("x-semaphore-user-id", "user-1")
          |> send_resp(200, "")
        end)

      assert headers["x-semaphore-user-id"] == "user-1"
      assert headers["x-semaphore-user-anonymous"] == "false"
    end

    test "a user id without an anonymous marker is marked as authenticated" do
      headers =
        call(fn conn ->
          conn
          |> org_headers()
          |> put_resp_header("x-semaphore-user-id", "user-1")
          |> send_resp(200, "")
        end)

      assert headers["x-semaphore-user-id"] == "user-1"
      assert headers["x-semaphore-user-anonymous"] == "false"
    end
  end

  describe "responses we must not touch" do
    test "a rejected request does not get identity headers" do
      headers = call(fn conn -> conn |> org_headers() |> send_resp(401, "Unauthorized") end)

      refute Map.has_key?(headers, "x-semaphore-user-id")
      refute Map.has_key?(headers, "x-semaphore-user-anonymous")
    end

    test "a redirect does not get identity headers" do
      headers =
        call(fn conn ->
          conn
          |> put_resp_header("location", "https://id.semaphoretest.test")
          |> send_resp(302, "")
        end)

      refute Map.has_key?(headers, "x-semaphore-user-id")
      refute Map.has_key?(headers, "x-semaphore-user-anonymous")
    end
  end

  describe "org-less responses" do
    test "an allowed anonymous response carries an empty user id" do
      headers = call(fn conn -> send_resp(conn, 200, "") end)

      assert headers["x-semaphore-user-id"] == ""
      assert headers["x-semaphore-user-anonymous"] == "true"
    end

    test "an authenticated response is marked as authenticated" do
      headers =
        call(fn conn ->
          conn
          |> put_resp_header("x-semaphore-user-id", "user-1")
          |> send_resp(200, "")
        end)

      assert headers["x-semaphore-user-id"] == "user-1"
      assert headers["x-semaphore-user-anonymous"] == "false"
    end
  end

  defp call(handler) do
    conn = conn(:get, "https://rt.semaphoretest.test/exauth/somepath")

    {_, headers, _} =
      conn
      |> Auth.EnsureIdentityHeaders.call([])
      |> handler.()
      |> sent_resp()

    Map.new(headers)
  end

  defp org_headers(conn) do
    conn
    |> put_resp_header("x-semaphore-org-username", "rt")
    |> put_resp_header("x-semaphore-org-id", "org-1")
  end
end
