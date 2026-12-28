defmodule FrontWeb.FailedActionTest do
  @moduledoc """
  An action that ends without a response is an error, with an error page and a report. Several
  actions end so when a service that they need answers with an error.
  """
  use FrontWeb.ConnCase

  import ExUnit.CaptureLog

  alias Support.Stubs.DB

  setup %{conn: conn} do
    Support.Stubs.init()
    Support.Stubs.build_shared_factories()
    user = DB.first(:users)
    organization = DB.first(:organizations)
    Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

    conn =
      conn
      |> put_req_header("x-semaphore-user-id", user.id)
      |> put_req_header("x-semaphore-org-id", organization.id)

    {:ok, conn: conn, project: DB.first(:projects)}
  end

  test "it isn't answered with an empty page", %{conn: conn, project: project} do
    GrpcMock.stub(PipelineMetricsMock, :describe_project_settings, fn _, _ ->
      raise GRPC.RPCError, status: :unavailable, message: "try again"
    end)

    path = "/projects/#{project.name}/insights/project_settings"

    capture_log(fn ->
      error = assert_raise RuntimeError, fn -> get(conn, path) end

      assert error.message =~
               "expected action/2 to return a Plug.Conn, all plugs must receive a connection " <>
                 "(conn) and return a connection, got: {:error, "

      assert_error_sent(500, fn -> get(conn, path) end)
    end)
  end
end
