defmodule FrontWeb.OrganizationRegistryControllerTest do
  use FrontWeb.ConnCase
  alias Support.Stubs.{DB, Feature, PermissionPatrol, Registry}

  @feature "secondary_hosted_agent_provider"

  setup %{conn: conn} do
    Cacheman.clear(:front)

    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    user_id = DB.first(:users) |> Map.get(:id)
    org_id = DB.first(:organizations) |> Map.get(:id)

    PermissionPatrol.remove_all_permissions()
    PermissionPatrol.add_permissions(org_id, user_id, ["organization.view"])

    Feature.setup_feature(@feature, state: :HIDDEN, quantity: 0)
    Feature.enable_feature(org_id, @feature)

    conn =
      conn
      |> put_req_header("x-semaphore-org-id", org_id)
      |> put_req_header("x-semaphore-user-id", user_id)

    [conn: conn, org_id: org_id, user_id: user_id]
  end

  defp allow_manage(%{org_id: org_id, user_id: user_id}) do
    PermissionPatrol.add_permissions(org_id, user_id, ["organization.general_settings.manage"])
    :ok
  end

  defp repository_names(org_id),
    do: :registry_repositories |> DB.filter(organization_id: org_id) |> Enum.map(& &1.name)

  describe "when the feature is off" do
    test "the page is not found", %{conn: conn, org_id: org_id} do
      Feature.disable_feature(org_id, @feature)

      conn = get(conn, "/settings/registry")

      assert html_response(conn, 404)
    end

    test "the settings menu has no registry link", %{conn: conn, org_id: org_id} do
      Feature.disable_feature(org_id, @feature)

      conn = get(conn, "/settings")

      refute html_response(conn, 200) =~ "Container registry"
    end
  end

  describe "when the registry API is not configured" do
    setup do
      endpoint = Application.get_env(:front, :registry_grpc_endpoint)
      Application.put_env(:front, :registry_grpc_endpoint, nil)
      on_exit(fn -> Application.put_env(:front, :registry_grpc_endpoint, endpoint) end)
    end

    test "the page is not found and the menu has no link", %{conn: conn} do
      assert conn |> get("/settings/registry") |> html_response(404)
      refute conn |> get("/settings") |> html_response(200) =~ "Container registry"
    end
  end

  describe "GET show as a viewer" do
    test "lists repositories without manage controls", %{conn: conn, org_id: org_id} do
      Registry.create(org_id, "team/app")
      Registry.create(org_id, "tools", state: :CREATING)

      response = conn |> get("/settings/registry") |> html_response(200)

      assert response =~ "Container registry"
      assert response =~ "2 of 100 repositories"
      assert response =~ "team/app"
      assert response =~ Registry.uri(org_id, "team/app")
      assert response =~ "Creating"
      assert response =~ "Images that are not pulled for 30 days are deleted."
      assert response =~ "$SEMAPHORE_REGISTRY_URL/team/app"
      refute response =~ ~s(data-test="registry-create")
      refute response =~ ~s(data-test="registry-delete")
    end

    test "shows the empty state", %{conn: conn} do
      response = conn |> get("/settings/registry") |> html_response(200)

      assert response =~ "No repositories yet."
      assert response =~ "Ask an organization admin to create one."
    end

    test "shows the registry link in the settings menu", %{conn: conn} do
      response = conn |> get("/settings") |> html_response(200)

      assert response =~ "Container registry"
    end

    test "cannot create, open the delete page or delete", %{conn: conn, org_id: org_id} do
      Registry.create(org_id, "app")

      assert conn
             |> post("/settings/registry", %{repository: %{name: "new"}})
             |> html_response(404)

      assert conn |> get("/settings/registry/delete/app") |> html_response(404)

      assert conn
             |> delete("/settings/registry/app", %{confirmation: %{name: "app"}})
             |> html_response(404)

      assert repository_names(org_id) == ["app"]
    end
  end

  describe "when the registry fails" do
    test "a refusal shows the registry as not available", %{conn: conn} do
      GrpcMock.stub(RegistryMock, :list_repositories, fn _, _ ->
        InternalApi.Registry.ListRepositoriesResponse.new(
          status:
            InternalApi.ResponseStatus.new(
              code: InternalApi.ResponseStatus.Code.value(:BAD_PARAM),
              message: "Registry repositories are not configured"
            )
        )
      end)

      response = conn |> get("/settings/registry") |> html_response(200)

      assert response =~ "The container registry is not available."
      assert response =~ "Registry repositories are not configured"
    end

    test "an unreachable registry shows the registry as not available", %{conn: conn} do
      GrpcMock.stub(RegistryMock, :list_repositories, fn _, _ ->
        raise GRPC.RPCError, status: 14, message: "unavailable"
      end)

      response = conn |> get("/settings/registry") |> html_response(200)

      assert response =~ "The container registry is not available."
      assert response =~ "Try again later."
    end
  end

  describe "as a manager" do
    setup [:allow_manage]

    test "shows the create form and delete links", %{conn: conn, org_id: org_id} do
      Registry.create(org_id, "app")

      response = conn |> get("/settings/registry") |> html_response(200)

      assert response =~ ~s(data-test="registry-create")
      assert response =~ ~s(data-test="registry-delete")
      assert response =~ "/settings/registry/delete/app"
    end

    test "creates a repository", %{conn: conn, org_id: org_id, user_id: user_id} do
      conn = post(conn, "/settings/registry", %{repository: %{name: " team/svc-1 "}})

      assert redirected_to(conn) == "/settings/registry"
      assert get_flash(conn, :notice) == "Repository team/svc-1 created."
      assert repository_names(org_id) == ["team/svc-1"]
      assert DB.first(:registry_repositories).created_by == user_id
    end

    test "refuses an invalid name and keeps it in the form", %{conn: conn, org_id: org_id} do
      response =
        conn
        |> post("/settings/registry", %{repository: %{name: "Team//App"}})
        |> html_response(422)

      assert response =~ ~s(data-test="registry-name-error")
      assert response =~ ~s(value="Team//App")
      assert repository_names(org_id) == []
    end

    test "shows the registry's refusal when the limit is reached", %{conn: conn, org_id: org_id} do
      Registry.set_limit(1)
      Registry.create(org_id, "app")

      response =
        conn
        |> post("/settings/registry", %{repository: %{name: "other"}})
        |> html_response(422)

      assert response =~ "The organization has reached its limit of repositories"
      assert response =~ "1 of 1 repositories"
      assert response =~ ~s(value="other")
      assert repository_names(org_id) == ["app"]
    end

    test "disables the form at the limit", %{conn: conn, org_id: org_id} do
      Registry.set_limit(1)
      Registry.create(org_id, "app")

      response = conn |> get("/settings/registry") |> html_response(200)

      assert response =~ "Delete one to create another."
      assert response =~ ~r/<input[^>]*disabled[^>]*id="repository_name"/
    end

    test "shows the confirmation page for a nested name", %{conn: conn, org_id: org_id} do
      Registry.create(org_id, "team/app")

      response = conn |> get("/settings/registry/delete/team/app") |> html_response(200)

      assert response =~ "Delete repository?"
      assert response =~ "team/app"
      assert response =~ ~s(action="/settings/registry/team/app")
    end

    test "keeps the repository when the confirmation does not match", %{
      conn: conn,
      org_id: org_id
    } do
      Registry.create(org_id, "team/app")

      response =
        conn
        |> delete("/settings/registry/team/app", %{confirmation: %{name: "team"}})
        |> html_response(422)

      assert response =~ ~s(data-test="registry-confirm-error")
      assert repository_names(org_id) == ["team/app"]
    end

    test "deletes a repository", %{conn: conn, org_id: org_id} do
      Registry.create(org_id, "team/app")
      Registry.create(org_id, "other")

      conn = delete(conn, "/settings/registry/team/app", %{confirmation: %{name: "team/app"}})

      assert redirected_to(conn) == "/settings/registry"
      assert get_flash(conn, :notice) == "Repository team/app deleted."
      assert repository_names(org_id) == ["other"]
    end

    test "shows the registry's refusal when deleting fails", %{conn: conn} do
      conn = delete(conn, "/settings/registry/missing", %{confirmation: %{name: "missing"}})

      assert redirected_to(conn) == "/settings/registry"
      assert get_flash(conn, :alert) == "No repository with this name"
    end
  end
end
