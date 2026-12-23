defmodule Dashboardhub.Wire.Test do
  @moduledoc """
  What callers of both APIs send and receive, as bytes.
  """

  use ExUnit.Case

  import Dashboardhub.Messages
  import Dashboardhub.Wire

  alias Dashboardhub.Repo
  alias Dashboardhub.Store

  @id "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
  @apis [:public, :internal]

  @name_format "name should contain only lowercase letters a-z, numbers 0-9, and dashes, no spaces"
  @name_uuid "name should not be in uuid format"
  @widget_types "widget type should be one of list_pipelines, list_workflows, duration_pipelines, ratio_pipelines"

  setup do
    Store.clear!()
    :ok
  end

  for api <- @apis do
    describe "#{api} API" do
      @api api

      test "create, get, update, list and delete answer with the same bytes" do
        widgets = [
          {"Main", "list_pipelines", [{"branch", "main"}, {"project_id", "p-1"}]},
          {"", "list_workflows", []}
        ]

        %{status: "0", body: body} =
          request(@api, :create, [dashboard("my-work", "My Work", widgets)])

        {id, created} = id_and_time()
        assert body == answer(@api, id, "my-work", "My Work", widgets, created, created)

        # A read gives the same answer, by name and by id.
        assert %{status: "0", body: ^body} = request(@api, :get, ["my-work"])
        assert %{status: "0", body: ^body} = request(@api, :get, [id])

        changed = [{"Ratio", "ratio_pipelines", [{"pipeline_file", ""}]}]

        %{status: "0", body: body} = request(@api, :update, [id, dashboard("other", "", changed)])

        [%{inserted_at: inserted_at, updated_at: updated_at}] = Repo.all(Repo.Dashboard)
        assert unix(inserted_at) == created
        assert body == answer(@api, id, "other", "Other", changed, created, unix(updated_at))

        assert %{status: "0", body: list} = request(@api, :list, [0, ""])
        assert list == bytes(1, body)

        deleted = if @api == :internal, do: string(1, id), else: ""
        assert %{status: "0", message: "", body: ^deleted} = request(@api, :delete, ["other"])
        assert Repo.all(Repo.Dashboard) == []
        assert %{status: "0", body: ""} = request(@api, :list, [0, ""])
      end

      test "a dashboard that doesn't exist" do
        for {method, args} <- [
              get: ["nope"],
              get: [@id],
              delete: ["nope"],
              delete: [@id],
              update: ["nope", dashboard("a", "", [])]
            ] do
          name = hd(args)
          message = "Dashboard #{name} not found"
          assert %{status: "5", message: ^message, body: nil} = request(@api, method, args)
        end

        # An upper case id is read as a name.
        upper = String.upcase(@id)
        message = "Dashboard #{upper} not found"
        assert %{status: "5", message: ^message} = request(@api, :get, [upper])
        assert %{status: "5", message: "Dashboard  not found"} = request(@api, :get, [""])
      end

      test "names" do
        for name <- ["a", "0", "a-", "a--b", "a-b-0-9", String.duplicate("a", 255)] do
          assert %{status: "0"} = request(@api, :create, [dashboard(name, "", [])]), name
          assert %{status: "0"} = request(@api, :get, [name])
        end

        for name <- [
              "-a",
              "-",
              "A",
              "a b",
              " a",
              "a_b",
              "a.b",
              "a/b",
              "a\\b",
              "a\n",
              "\na",
              "a\nb",
              "a\r",
              "a\t",
              "é",
              "aé",
              "ﬁ",
              "а",
              "a\u0301",
              "１",
              "٣",
              "K",
              "ſ",
              "a\u200b",
              "日本",
              "🚀",
              "a]",
              "a^",
              "a$",
              "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
            ] do
          assert %{status: "3", message: @name_format, body: nil} =
                   request(@api, :create, [dashboard(name, "", [])]),
                 inspect(name)
        end

        for name <- [@id, "x" <> @id, @id <> "-x", "A " <> @id <> "\n"] do
          assert %{status: "3", message: @name_uuid} =
                   request(@api, :create, [dashboard(name, "", [])])
        end

        assert %{status: "3", message: "name has already been taken"} =
                 request(@api, :create, [dashboard("a", "", [])])

        # A missing name is refused, but not explained.
        assert %{status: "3", message: @name_format} =
                 request(@api, :create, [dashboard("", "", [])])
      end

      test "widget types and filters" do
        for type <- ["", "nope", "List_pipelines", "list_pipelines ", "Elixir.Kernel"] do
          widgets = [{"ok", "list_pipelines", []}, {"bad", type, []}]

          assert %{status: "3", message: @widget_types} =
                   request(@api, :create, [dashboard("w", "", widgets)])
        end

        common = "project_id, branch, pipeline_file"

        for {type, allowed, refused} <- [
              {"list_pipelines", common, "github_uid"},
              {"duration_pipelines", common, "github_uid"},
              {"ratio_pipelines", common, "Branch"},
              {"list_workflows", "project_id, branch, github_uid", "pipeline_file"}
            ] do
          filters = [{"branch", "main"}, {refused, "x"}]
          message = "widget #{type} should have only these filters #{allowed}"

          assert %{status: "3", message: ^message} =
                   request(@api, :create, [dashboard("w", "", [{"w", type, filters}])])
        end

        # One message for all wrong widgets, each type named once.
        widgets =
          for type <- ["list_workflows", "list_pipelines", "list_workflows"],
              do: {"w", type, [{"", ""}]}

        message =
          "widget list_workflows should have only these filters project_id, branch, github_uid, " <>
            "widget list_pipelines should have only these filters project_id, branch, pipeline_file"

        assert %{status: "3", message: ^message} =
                 request(@api, :create, [dashboard("w", "", widgets)])

        assert Repo.all(Repo.Dashboard) == []
      end

      test "an update is checked like a new dashboard" do
        for name <- ["a", "b"], do: request(@api, :create, [dashboard(name, "", [])])

        assert %{status: "3", message: "name has already been taken"} =
                 request(@api, :update, ["a", dashboard("b", "", [])])

        assert %{status: "3", message: @name_format} =
                 request(@api, :update, ["a", dashboard("B", "", [])])

        assert %{status: "3", message: @name_uuid} =
                 request(@api, :update, ["a", dashboard(@id, "", [])])

        assert %{status: "3", message: @widget_types} =
                 request(@api, :update, ["a", dashboard("a", "", [{"", "x", []}])])

        assert %{status: "0"} = request(@api, :update, ["a", dashboard("a", "", [])])
      end

      test "a request that the service can't handle" do
        # A dashboard without its two parts, and an id with something around it.
        for {method, args} <- [
              create: [""],
              create: [bytes(1, string(1, "a"))],
              create: [bytes(2, "")],
              update: ["a", bytes(1, string(1, "a"))],
              get: ["x" <> @id]
            ] do
          assert %{status: "2", message: message, body: nil} = request(@api, method, args)
          assert is_binary(message)
        end

        assert Repo.all(Repo.Dashboard) == []
      end

      test "a name and a title at the limit of the column" do
        assert %{status: "2"} =
                 request(@api, :create, [dashboard(String.duplicate("a", 256), "", [])])

        assert %{status: "0"} =
                 request(@api, :create, [dashboard("a", String.duplicate("é", 5_000), [])])
      end

      test "the page size" do
        for name <- ["a", "b", "c"], do: request(@api, :create, [dashboard(name, "", [])])

        for {size, count} <- [{0, 3}, {1, 1}, {2, 2}, {100, 3}, {-1, 1}, {-100, 1}] do
          assert %{status: "0", body: body} = request(@api, :list, [size, ""])
          assert Enum.count(fields(body), &match?({1, _}, &1)) == count
        end

        assert %{status: "3", message: "Page size can't exceed 100"} =
                 request(@api, :list, [101, ""])
      end
    end
  end

  test "an organization sees only its own dashboards" do
    request(:public, :create, [dashboard("mine", "", [])])
    other = "12345678-1234-5678-0000-020202020202"
    public = "/semaphore.dashboards.v1alpha.DashboardsApi/"
    internal = "/InternalApi.Dashboardhub.DashboardsService/"
    headers = [{"x-semaphore-org-id", other}, {"x-semaphore-user-id", user()}]

    assert %{status: "0", body: ""} = call(public <> "ListDashboards", "", headers)
    assert %{status: "5"} = call(public <> "GetDashboard", string(1, "mine"), headers)
    assert %{status: "0", body: ""} = call(internal <> "List", meta(other))
    assert %{status: "5"} = call(internal <> "Describe", meta(other) <> string(2, "mine"))
    assert %{status: "5"} = call(internal <> "Destroy", meta(other) <> string(2, "mine"))
  end

  test "a call without its organization or user" do
    path = "/semaphore.dashboards.v1alpha.DashboardsApi/ListDashboards"
    assert %{status: "2"} = call(path, "")
    assert %{status: "2"} = call(path, "", [{"x-semaphore-org-id", org()}])
    assert %{status: "2"} = call(path, "", [{"x-semaphore-user-id", user()}])

    assert %{status: "2"} =
             call(path, "", [{"x-semaphore-org-id", "x"}, {"x-semaphore-user-id", user()}])

    path = "/InternalApi.Dashboardhub.DashboardsService/List"
    assert %{status: "2"} = call(path, "")
    assert %{status: "2"} = call(path, meta(""))
    assert %{status: "2"} = call(path, meta("x"))
    # The internal API doesn't look at the user.
    assert %{status: "0"} = call(path, meta(org(), ""))
  end

  test "a request of 5 MB, and its answer" do
    alias Semaphore.Dashboards.V1alpha.{Dashboard, DashboardsApi}

    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    title = String.duplicate("a", 5_000_000)
    metadata = %Dashboard.Metadata{name: "large", title: title}
    headers = %{"x-semaphore-org-id" => org(), "x-semaphore-user-id" => user()}

    assert {:ok, %{metadata: %{name: "large", title: ^title}}} =
             DashboardsApi.Stub.create_dashboard(
               channel,
               %Dashboard{metadata: metadata, spec: %Dashboard.Spec{}},
               metadata: headers
             )
  end

  test "the health check answers that it is serving" do
    path = "/grpc.health.v1.Health/Check"
    assert %{status: "0", body: <<8, 1>>} = call(path, "")
    assert %{status: "0", body: <<8, 1>>} = call(path, string(1, "anything"))
  end

  defp id_and_time do
    [%{id: id, inserted_at: time, updated_at: time}] = Repo.all(Repo.Dashboard)
    {id, unix(time)}
  end

  defp unix(time), do: time |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix()
end
