defmodule Dashboardhub.PublicGrpcApi.Test do
  use ExUnit.Case

  import ExUnit.CaptureLog

  @org_id "12345678-1234-5678-0000-010101010101"
  @user_id "12345678-1234-5678-0000-010101010102"

  @options [
    timeout: 1_000_000,
    metadata: %{
      "x-semaphore-user-id" => @user_id,
      "x-semaphore-org-id" => @org_id
    }
  ]

  alias Semaphore.Dashboards.V1alpha.{
    DashboardsApi,
    Dashboard,
    ListDashboardsRequest,
    GetDashboardRequest,
    DeleteDashboardRequest,
    UpdateDashboardRequest,
    Empty
  }

  alias Dashboardhub.Store
  alias InternalApi.RBAC.ListUserPermissionsResponse
  alias Support.FakeServices.RbacService

  @view "organization.dashboards.view"
  @manage "organization.dashboards.manage"

  @permission_denied 7
  @unavailable 14

  setup do
    Store.clear!()
    grant([@view, @manage])

    :ok
  end

  describe "authorization" do
    test "asks for the organization permissions of the caller" do
      test_pid = self()

      FunRegistry.set!(RbacService, :list_user_permissions, fn req, _ ->
        send(test_pid, {:rbac_request, req})
        %ListUserPermissionsResponse{permissions: [@view, @manage]}
      end)

      for {_name, call} <- view_calls() ++ manage_calls() do
        call.(@options)

        assert_receive {:rbac_request, req}
        assert req.org_id == @org_id
        assert req.user_id == @user_id
        assert req.project_id == ""
      end
    end

    test "user without permissions => every call is refused and nothing changes" do
      {:ok, _} = create("dashboard")
      grant([])

      for {name, call} <- view_calls() ++ manage_calls() do
        assert_refused(name, call.(@options), @permission_denied)
      end

      assert_only_original_dashboard()
    end

    test "user with other permissions only => every call is refused and nothing changes" do
      {:ok, _} = create("dashboard")
      grant(["organization.view", "organization.secrets.manage"])

      for {name, call} <- view_calls() ++ manage_calls() do
        assert_refused(name, call.(@options), @permission_denied)
      end

      assert_only_original_dashboard()
    end

    test "user who can only view => can list and get, can't change anything" do
      {:ok, _} = create("dashboard")
      grant([@view])

      for {name, call} <- view_calls() do
        assert {^name, {:ok, _}} = {name, call.(@options)}
      end

      for {name, call} <- manage_calls() do
        assert_refused(name, call.(@options), @permission_denied)
      end

      assert_only_original_dashboard()
    end

    test "user who can only manage => can't list or get" do
      {:ok, _} = create("dashboard")
      grant([@manage])

      for {name, call} <- view_calls() do
        assert_refused(name, call.(@options), @permission_denied)
      end

      for {name, call} <- manage_calls() do
        assert {^name, {:ok, _}} = {name, call.(@options)}
      end
    end

    test "refused user gets the same answer for a dashboard that doesn't exist" do
      grant([])

      for {name, call} <- view_calls() ++ manage_calls() do
        assert_refused(name, call.(@options), @permission_denied)
      end
    end

    test "permissions can't be fetched => every call fails and nothing changes" do
      {:ok, _} = create("dashboard")

      FunRegistry.set!(RbacService, :list_user_permissions, fn _, _ ->
        raise GRPC.RPCError, status: :internal, message: "rbac is down"
      end)

      for {name, call} <- view_calls() ++ manage_calls() do
        assert_refused(name, call.(@options), @unavailable)
      end

      assert_only_original_dashboard()
    end

    test "user or organization is missing => every call is refused without asking RBAC" do
      {:ok, _} = create("dashboard")

      test_pid = self()

      FunRegistry.set!(RbacService, :list_user_permissions, fn _, _ ->
        send(test_pid, :rbac_called)
        %ListUserPermissionsResponse{permissions: [@view, @manage]}
      end)

      for metadata <- [
            %{},
            %{"x-semaphore-org-id" => @org_id},
            %{"x-semaphore-user-id" => @user_id},
            %{"x-semaphore-org-id" => @org_id, "x-semaphore-user-id" => ""},
            %{"x-semaphore-org-id" => "", "x-semaphore-user-id" => @user_id}
          ],
          {name, call} <- view_calls() ++ manage_calls() do
        assert_refused(name, call.(metadata: metadata), @permission_denied)
      end

      refute_received :rbac_called
      assert_only_original_dashboard()
    end

    test "every refused call is logged with the caller and the missing permission" do
      grant([])

      for {calls, permission} <- [{view_calls(), @view}, {manage_calls(), @manage}],
          {name, call} <- calls do
        log = capture_log(fn -> assert_refused(name, call.(@options), @permission_denied) end)

        assert log =~
                 "Permission denied org_id=#{inspect(@org_id)} user_id=#{inspect(@user_id)} permission=#{permission}"
      end
    end

    test "call refused because the user is missing is logged" do
      for {name, call} <- view_calls() ++ manage_calls() do
        log =
          capture_log(fn ->
            result = call.(metadata: %{"x-semaphore-org-id" => @org_id})
            assert_refused(name, result, @permission_denied)
          end)

        assert log =~ "Permission denied org_id=#{inspect(@org_id)} user_id=nil"
      end
    end

    test "allowed calls and failed permission checks are not logged as refused" do
      {:ok, _} = create("dashboard")

      log =
        capture_log(fn ->
          for {name, call} <- view_calls() ++ manage_calls() do
            assert {^name, {:ok, _}} = {name, call.(@options)}
          end

          FunRegistry.set!(RbacService, :list_user_permissions, fn _, _ ->
            raise GRPC.RPCError, status: :internal, message: "rbac is down"
          end)

          for {name, call} <- view_calls() ++ manage_calls() do
            assert_refused(name, call.(@options), @unavailable)
          end
        end)

      assert log =~ "Listing permissions failed"
      refute log =~ "Permission denied"
    end
  end

  describe ".create_dashboard" do
    test "saves the dashboard to the store" do
      create("dashboard")

      {:ok, dashboard} = Store.get(@org_id, "dashboard")

      assert dashboard.name == "dashboard"
      refute dashboard.id == nil
      refute dashboard.id == ""
      assert dashboard.org_id == @org_id
      refute dashboard.inserted_at == nil
      refute dashboard.inserted_at == ""
    end

    test "when saving succeeded => it returns the dashboard" do
      {:ok, response} = create("dashboard", "My Work")

      assert response.metadata.name == "dashboard"
      assert response.metadata.title == "My Work"
    end

    test "when not passing title => it copies title from name" do
      {:ok, response} = create("my-work")

      assert response.metadata.name == "my-work"
      assert response.metadata.title == "My Work"
    end

    test "raises error if the name is not unique" do
      {:ok, _} = create("dashboard")
      {:error, response2} = create("dashboard")

      assert response2.message == "name has already been taken"
      assert response2.status == 3
    end

    test "raises error if the name is in uuid format" do
      {:error, response} = create("ccac883d-9d2d-4ba8-8f0a-438489120ac4")

      assert response.message == "name should not be in uuid format"
      assert response.status == 3
    end

    test "raises error if the name is in invalid format" do
      {:error, response} = create("My Work")

      assert response.message ==
               "name should contain only lowercase letters a-z, numbers 0-9, and dashes, no spaces"

      assert response.status == 3
    end

    test "raises error if one of widgets has invalid type" do
      {:error, response} = create("My Work", "", "foo_bar")

      assert response.message ==
               "widget type should be one of list_pipelines, list_workflows, duration_pipelines, ratio_pipelines"

      assert response.status == 3
    end

    test "raises error if one of widgets has invalid filters" do
      filters = %{
        "foo" => "bar"
      }

      {:error, response} = create("list_pipelines", filters)

      assert response.message ==
               "widget list_pipelines should have only these filters project_id, branch, pipeline_file"

      assert response.status == 3
    end
  end

  describe ".update_dashboard" do
    test "when the dashboard is not present => it returns error" do
      req = %UpdateDashboardRequest{id_or_name: "foo", dashboard: dashboard()}

      {:error, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.message == "Dashboard foo not found"
    end

    test "when saving succeeded => it returns the dashboard" do
      {:ok, dashboard} = create("foo")

      req = %UpdateDashboardRequest{
        id_or_name: dashboard.metadata.id,
        dashboard: dashboard("bar")
      }

      {:ok, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.metadata.name == "bar"
    end

    test "when not passing title => it copies title from name" do
      {:ok, dashboard} = create("foo")

      req = %UpdateDashboardRequest{
        id_or_name: dashboard.metadata.id,
        dashboard: dashboard("my-work")
      }

      {:ok, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.metadata.name == "my-work"
      assert response.metadata.title == "My Work"
    end

    test "raises error if the name is not unique" do
      {:ok, _} = create("foo")
      {:ok, dashboard} = create("bar")

      req = %UpdateDashboardRequest{
        id_or_name: dashboard.metadata.id,
        dashboard: dashboard("foo")
      }

      {:error, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.message == "name has already been taken"
      assert response.status == 3
    end

    test "raises error if the name is in uuid format" do
      {:ok, dashboard} = create("bar")

      req = %UpdateDashboardRequest{
        id_or_name: dashboard.metadata.id,
        dashboard: dashboard(Ecto.UUID.generate())
      }

      {:error, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.message == "name should not be in uuid format"
      assert response.status == 3
    end

    test "raises error if the name is in invalid format" do
      {:ok, dashboard} = create("bar")

      req = %UpdateDashboardRequest{
        id_or_name: dashboard.metadata.id,
        dashboard: dashboard("My Work")
      }

      {:error, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.message ==
               "name should contain only lowercase letters a-z, numbers 0-9, and dashes, no spaces"

      assert response.status == 3
    end

    test "raises error if one of widgets has invalid type" do
      {:ok, dashboard} = create("bar")

      req = %UpdateDashboardRequest{
        id_or_name: dashboard.metadata.id,
        dashboard: dashboard("My Work", "", "foo_bar")
      }

      {:error, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.message ==
               "widget type should be one of list_pipelines, list_workflows, duration_pipelines, ratio_pipelines"

      assert response.status == 3
    end

    test "raises error if one of widgets has invalid filters" do
      filters = %{
        "foo" => "bar"
      }

      {:ok, dashboard} = create("bar")

      req = %UpdateDashboardRequest{
        id_or_name: dashboard.metadata.id,
        dashboard: dashboard("list_pipelines", filters)
      }

      {:error, response} = DashboardsApi.Stub.update_dashboard(channel(), req, @options)

      assert response.message ==
               "widget list_pipelines should have only these filters project_id, branch, pipeline_file"

      assert response.status == 3
    end
  end

  describe ".list_dashboards" do
    test "when the users is authorized to see dashboards => it returns dashboards" do
      create("dashboard-1")
      create("dashboard-2")

      req = %ListDashboardsRequest{}

      {:ok, response} = DashboardsApi.Stub.list_dashboards(channel(), req, @options)

      assert Enum.count(response.dashboards) == 2

      assert Enum.map(response.dashboards, fn s -> s.metadata.name end) |> Enum.sort() == [
               "dashboard-1",
               "dashboard-2"
             ]
    end
  end

  describe ".get_dashboard" do
    test "when the users is authorized to see dashboard and we are fetching by name => it returns dashboard" do
      create()

      req = %GetDashboardRequest{id_or_name: "dashboard"}

      {:ok, response} = DashboardsApi.Stub.get_dashboard(channel(), req, @options)

      assert response.metadata.name == "dashboard"
    end

    test "when the users is authorized to see dashboard and we are fetching by id => it returns dashboard" do
      {:ok, dashboard} = create()

      req = %GetDashboardRequest{id_or_name: dashboard.metadata.id}

      {:ok, response} = DashboardsApi.Stub.get_dashboard(channel(), req, @options)

      assert response.metadata.id == dashboard.metadata.id
    end

    test "when the dashboard is not present => it returns error" do
      req = %GetDashboardRequest{id_or_name: "foo"}

      {:error, response} = DashboardsApi.Stub.get_dashboard(channel(), req, @options)

      assert response.message == "Dashboard foo not found"
    end
  end

  describe ".delete_dashboard" do
    test "deletes existing dashboards and returns empty response" do
      create("dashboard")

      assert {:ok, _} = Store.get(@org_id, "dashboard")

      req = %DeleteDashboardRequest{id_or_name: "dashboard"}

      {:ok, response} = DashboardsApi.Stub.delete_dashboard(channel(), req, @options)

      assert response == %Empty{}
      assert {:error, :not_found} = Store.get(@org_id, "dashboard")
    end

    test "raise error if trying to delete a non-existing dashboard" do
      assert {:error, :not_found} = Store.get(@org_id, "dashboard")

      req = %DeleteDashboardRequest{id_or_name: "dashboard"}

      {:error, response} = DashboardsApi.Stub.delete_dashboard(channel(), req, @options)

      assert response.message == "Dashboard dashboard not found"
    end
  end

  def create, do: create(dashboard())
  def create(name) when is_binary(name), do: create(dashboard(name))

  def create(dashboard) do
    DashboardsApi.Stub.create_dashboard(channel(), dashboard, @options)
  end

  def create(widget_type, filters) when is_map(filters),
    do: create(dashboard(widget_type, filters))

  def create(name, title), do: create(dashboard(name, title))
  def create(name, title, widget_type), do: create(dashboard(name, title, widget_type))

  defp dashboard(widget_type, filters) when is_map(filters),
    do: dashboard("dashboard", "title", widget_type, filters)

  defp dashboard(
         name \\ "dashboard",
         title \\ "",
         widget_type \\ "list_pipelines",
         filters \\ %{}
       ) do
    %Dashboard{
      metadata: %Dashboard.Metadata{name: name, title: title},
      spec: %Dashboard.Spec{
        widgets: [
          %Dashboard.Spec.Widget{
            name: "Widget 1",
            type: widget_type,
            filters: filters
          }
        ]
      }
    }
  end

  defp grant(permissions) do
    FunRegistry.set!(RbacService, :list_user_permissions, fn _, _ ->
      %ListUserPermissionsResponse{permissions: permissions}
    end)
  end

  defp view_calls do
    [
      list: &DashboardsApi.Stub.list_dashboards(channel(), %ListDashboardsRequest{}, &1),
      get:
        &DashboardsApi.Stub.get_dashboard(
          channel(),
          %GetDashboardRequest{id_or_name: "dashboard"},
          &1
        )
    ]
  end

  # Ordered so that each call succeeds when "dashboard" exists and the user can manage it.
  defp manage_calls do
    [
      create: &DashboardsApi.Stub.create_dashboard(channel(), dashboard("another"), &1),
      update:
        &DashboardsApi.Stub.update_dashboard(
          channel(),
          %UpdateDashboardRequest{
            id_or_name: "dashboard",
            dashboard: dashboard("dashboard", "Changed")
          },
          &1
        ),
      delete:
        &DashboardsApi.Stub.delete_dashboard(
          channel(),
          %DeleteDashboardRequest{id_or_name: "dashboard"},
          &1
        )
    ]
  end

  defp assert_refused(name, result, status) do
    assert {^name, {:error, %GRPC.RPCError{status: ^status}}} = {name, result}
  end

  defp assert_only_original_dashboard do
    assert {:ok, [dashboard]} = Store.list(@org_id)
    assert dashboard.name == "dashboard"
    assert dashboard.content["metadata"]["title"] != "Changed"
    assert dashboard.updated_at == dashboard.inserted_at
  end

  defp channel do
    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    channel
  end
end
