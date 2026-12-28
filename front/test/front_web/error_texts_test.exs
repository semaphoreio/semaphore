defmodule FrontWeb.ErrorTextsTest do
  @moduledoc """
  The text of a gRPC error travels encoded in a header, and users see it as the service wrote it.
  """

  use FrontWeb.ConnCase

  alias Support.Stubs.{DB, PermissionPatrol}

  @moduletag capture_log: true

  @text ~s(name 'žaba' isn't valid: 日本 <b>"a & b"</b>)

  setup %{conn: conn} do
    Support.Stubs.build_shared_factories()
    org = DB.first(:organizations)
    user = DB.first(:users)
    PermissionPatrol.allow_everything(org.id, user.id)

    conn =
      conn
      |> put_req_header("x-semaphore-org-id", org.id)
      |> put_req_header("x-semaphore-user-id", user.id)

    {:ok, conn: conn, org: org}
  end

  test "of a notification that isn't created or updated", %{conn: conn} do
    fail(NotificationMock, :create_notification, 3)
    fail(NotificationMock, :update_notification, 3)
    id = DB.first(:notifications).id

    params = %{
      "name" => "a",
      "rule_1" => %{
        "name" => "a",
        "projects" => "a",
        "branches" => "",
        "pipelines" => "",
        "results" => "",
        "slack_channels" => "",
        "slack_endpoint" => "",
        "webhook_endpoint" => "",
        "webhook_secret" => ""
      }
    }

    assert conn |> post("/notifications/new", params) |> get_flash(:alert) == @text
    assert conn |> put("/notifications/#{id}", params) |> get_flash(:alert) == @text
  end

  test "of an agent type that isn't created or updated", %{conn: conn, org: org} do
    Support.Stubs.SelfHostedAgent.create(org.id, "s1-a")
    fail(SelfHostedAgentsMock, :create, 3)
    fail(SelfHostedAgentsMock, :update, 3)

    settings = %{
      "agent_name_assignment_origin" => "ASSIGNMENT_ORIGIN_AGENT",
      "agent_name_release_after" => "0"
    }

    params = %{"name" => "s1-a", "self_hosted_agent" => settings}
    created = post(conn, "/self_hosted_agents", params)
    updated = put(conn, "/self_hosted_agents/s1-a", params)
    json = put(conn, "/self_hosted_agents/s1-a?format=json", params)

    assert get_flash(created, :alert) == "Error creating agent type: " <> @text
    assert get_flash(updated, :alert) == "Error updating agent type: " <> @text
    assert json_response(json, 422) == %{"message" => "Error updating agent type: " <> @text}
  end

  test "of a group that isn't modified", %{conn: conn} do
    fail(GroupsMock, :modify_group, 5)
    path = "/groups/#{Ecto.UUID.generate()}?name=a&description=a"

    assert conn |> put(path) |> get_flash(:alert) == @text
  end

  test "of members that aren't invited", %{conn: conn} do
    fail(GuardMock, :invite_collaborators, 3)

    assert conn |> post("/people", github_handle: "a") |> get_flash(:alert) == @text
  end

  defp fail(service, function, status) do
    GrpcMock.stub(service, function, fn _, _ ->
      raise GRPC.RPCError, status: status, message: @text
    end)
  end
end
