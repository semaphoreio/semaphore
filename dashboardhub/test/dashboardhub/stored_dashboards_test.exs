defmodule Dashboardhub.StoredDashboards.Test do
  @moduledoc """
  Dashboards are stored as JSON made from the message of the caller. Two versions of the service
  run side by side during a deploy, so both have to write the same JSON and read each other's.

  `stored_dashboards.json` holds the text that Postgres prints for the content of each case.
  """

  use ExUnit.Case

  import Dashboardhub.Messages
  import Dashboardhub.Wire

  alias Dashboardhub.Repo
  alias Dashboardhub.Store

  @fixtures "test/fixtures/stored_dashboards.json"
  @id "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
  @apis [:public, :internal]

  @all_filters [{"branch", "main"}, {"pipeline_file", ".semaphore/a.yml"}, {"project_id", "p"}]

  # Name of the case => {name, title, widgets} as the caller sends them. The filters are in the
  # order of an answer.
  @cases %{
    "every widget type with every filter" =>
      {"all", "All",
       [
         {"One", "list_pipelines", @all_filters},
         {"Two", "duration_pipelines", @all_filters},
         {"Three", "ratio_pipelines", @all_filters},
         {"Four", "list_workflows", [{"branch", "b"}, {"github_uid", "7"}, {"project_id", "p"}]}
       ]},
    "every widget type without filters" =>
      {"no-filters", "No filters",
       [
         {"One", "list_pipelines", []},
         {"Two", "duration_pipelines", []},
         {"Three", "ratio_pipelines", []},
         {"Four", "list_workflows", []}
       ]},
    "empty filter values" =>
      {"empty-values", "t", [{"w", "list_pipelines", [{"branch", ""}, {"project_id", ""}]}]},
    "a widget without a name" => {"no-widget-name", "t", [{"", "list_pipelines", []}]},
    "equal widgets" =>
      {"equal", "t", [{"w", "ratio_pipelines", []}, {"w", "ratio_pipelines", []}]},
    "no widgets" => {"no-widgets", "t", []},
    "no title" => {"my-2nd--dashboard-", "", []},
    "a title of spaces" => {"spaces", "  ", []},
    "text that JSON has to escape" =>
      {"escaped", "\"q\" \\ / </b> &amp; \n\r\t\b\f\u0001\u001f\u007f\u0085\u2028\u2029",
       [{"{\"a\": 1}\\u0041", "list_pipelines", [{"branch", "a\\b\"c\n"}]}]},
    "text in other scripts" =>
      {"scripts", "Žözé Дир 日本 e\u0301 🚀\u{10FFFF}",
       [{"👩‍💻", "list_workflows", [{"branch", "ветка"}]}]},
    "text that looks like another type" =>
      {"0", "null", [{"true", "list_pipelines", [{"branch", "1.0"}, {"pipeline_file", "[]"}]}]}
  }

  setup do
    Store.clear!()
    :ok
  end

  for api <- @apis, {label, {name, title, widgets}} <- @cases do
    @api api
    @label label
    @message {name, title, widgets}

    test "#{api} API stores and answers: #{label}" do
      {name, title, widgets} = @message
      message = dashboard(name, title, widgets)

      assert %{status: "0", body: created} = request(@api, :create, [message])
      assert stored_text() == fixture(@label)

      # The same text is written by an update.
      request(@api, :update, [name, dashboard("changed", "changed", [])])
      assert %{status: "0", body: updated} = request(@api, :update, ["changed", message])
      assert stored_text() == fixture(@label)
      assert widgets_of(updated) == widgets(widgets)
      assert widgets_of(created) == widgets(widgets)
    end

    test "#{api} API reads a stored row: #{label}" do
      {name, title, widgets} = @message
      insert(name, fixture(@label), "2024-02-29 23:59:59", "2025-01-01 00:00:00")

      title = if title == "", do: "My 2nd Dashboard", else: title
      expected = answer(@api, @id, name, title, widgets, 1_709_251_199, 1_735_689_600)

      assert %{status: "0", body: ^expected} = request(@api, :get, [name])
    end
  end

  test "what the caller sends as id and times isn't used, fields we don't know are dropped" do
    unknown = bytes(200, "x") <> int(201, 7)

    metadata =
      string(1, "no-widgets") <>
        string(2, @id) <> string(3, "t") <> int(4, 1) <> int(5, 2) <> string(6, "org") <> unknown

    message = bytes(1, metadata) <> bytes(2, unknown) <> unknown

    for api <- @apis do
      Store.clear!()
      assert %{status: "0"} = request(api, :create, [message])

      expected = String.replace(fixture("no widgets"), ~s("id": ""), ~s("id": "#{@id}"))

      assert stored_text() == expected
      assert [%{id: id}] = Repo.all(Repo.Dashboard)
      assert id != @id
    end
  end

  test "a filter that is sent twice counts once, the last value wins" do
    filters = bytes(3, string(1, "branch") <> string(2, "a")) <> bytes(3, string(1, "branch"))
    widget = string(1, "w") <> string(2, "list_pipelines") <> filters
    message = bytes(1, string(1, "twice")) <> bytes(2, bytes(2, widget))

    assert %{status: "0", body: body} = request(:public, :create, [message])
    assert widgets_of(body) == widgets([{"w", "list_pipelines", [{"branch", ""}]}])
  end

  test "rows with missing or additional keys are still read" do
    content = ~s({"extra": 1, "spec": {"widgets": [{"type": "list_pipelines"}]}, "metadata": {}})
    insert("bare", content, "2024-02-29 23:59:59", "2024-02-29 23:59:59")
    metadata = string(2, @id) <> int(4, 1_709_251_199) <> int(5, 1_709_251_199)
    widgets = widgets([{"", "list_pipelines", []}])

    assert %{status: "0", body: body} = request(:public, :get, ["bare"])
    assert body == bytes(1, metadata) <> bytes(2, widgets)

    assert %{status: "0", body: body} = request(:internal, :get, ["bare"])
    assert body == bytes(1, metadata <> string(6, org())) <> bytes(2, widgets)
  end

  defp insert(name, content, inserted_at, updated_at) do
    Repo.query!(
      "INSERT INTO dashboards (id, org_id, name, content, inserted_at, updated_at) " <>
        "VALUES ('#{@id}', '#{org()}', $1, $2::text::jsonb, '#{inserted_at}', '#{updated_at}')",
      [name, content]
    )
  end

  defp stored_text do
    %{rows: [[text]]} = Repo.query!("SELECT content::text FROM dashboards")
    text
  end

  defp widgets_of(dashboard) do
    case List.keyfind(fields(dashboard), 2, 0) do
      {2, widgets} -> widgets
      nil -> ""
    end
  end

  defp fixture(label), do: @fixtures |> File.read!() |> Jason.decode!() |> Map.fetch!(label)
end
