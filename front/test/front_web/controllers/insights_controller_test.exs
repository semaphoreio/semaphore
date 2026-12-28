defmodule FrontWeb.InsightsControllerTest do
  use FrontWeb.ConnCase
  doctest FrontWeb.InsightsController
  import Mock
  alias Support.Stubs.DB

  @moduletag :insights

  setup %{conn: conn} do
    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    project = DB.first(:projects)

    %{project: project, conn: conn}
  end

  describe "GET project performance metrics" do
    test "returns 200", %{conn: conn, project: project} do
      response =
        conn
        |> get("/projects/#{project.name}/insights")
        |> html_response(200)

      # DOM elements in place?
      assert response =~ "<span>Insights</span>"
      assert response =~ "id=\"insights-app\""

      # JavaScript configuration in place?
      assert response =~ "\"defaultBranchName\":"
      assert response =~ "\"pipelinePerformanceUrl\":"
      assert response =~ "\"pipelineFrequencyUrl\":"
      assert response =~ "\"pipelineReliabilityUrl\":"
      assert response =~ "\"summaryUrl\":"
    end

    test "encodes the CI branch name in the page config", %{
      conn: conn,
      project: project
    } do
      with_mock Front.Models.ProjectMetrics, [:passthrough],
        insights_project_settings: fn _ ->
          {:ok, %{ci_branch_name: "<b>x</b>"}}
        end do
        html = conn |> get("/projects/#{project.name}/insights") |> html_response(200)

        assert html =~
                 ~s|"defaultBranchName":"\\u003Cb\\u003Ex\\u003C/b\\u003E"|

        refute html =~ "<b>x</b>"
      end
    end
  end
end
