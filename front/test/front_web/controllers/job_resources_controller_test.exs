defmodule FrontWeb.JobResourcesControllerTest do
  use FrontWeb.ConnCase

  import Mock

  alias InternalApi.ServerFarm.Job.DescribeResponse
  alias InternalApi.ServerFarm.Job.Job
  alias Support.Stubs.DB

  @url "http://metrics.test:8080"
  @t0 1_795_644_785

  setup %{conn: conn} do
    Cacheman.clear(:front)
    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    previous = Application.get_env(:front, :job_metrics_url)
    Application.put_env(:front, :job_metrics_url, @url)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:front, :job_metrics_url, previous),
        else: Application.delete_env(:front, :job_metrics_url)
    end)

    user = DB.first(:users)
    organization = DB.first(:organizations)
    Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

    conn =
      conn
      |> put_req_header("x-semaphore-user-id", user.id)
      |> put_req_header("x-semaphore-org-id", organization.id)

    task = DB.first(:tasks)
    job = Support.Stubs.Task.create_job(task, id: Ecto.UUID.generate())
    stub_job_describe(state: :FINISHED, self_hosted: false)

    {:ok, %{conn: conn, job: job, org_id: organization.id, workflow: DB.first(:workflows)}}
  end

  defp stub_job_describe(opts) do
    GrpcMock.stub(InternalJobMock, :describe, fn req, _ ->
      job = DB.find(:jobs, req.job_id)
      task = DB.find(:tasks, job.task_id)
      task_job = job |> DB.extract(:api_model)

      DescribeResponse.new(
        status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
        job:
          Job.new(
            id: task_job.id,
            project_id: task.project_id,
            branch_id: task.branch_id,
            hook_id: task.api_model.hook_id,
            ppl_id: task.api_model.ppl_id,
            timeline:
              Job.Timeline.new(
                started_at: Google.Protobuf.Timestamp.new(seconds: @t0),
                finished_at:
                  Google.Protobuf.Timestamp.new(seconds: opts[:finished_at] || @t0 + 20)
              ),
            state: Job.State.value(opts[:state]),
            result: Job.Result.value(:PASSED),
            machine_type: "f1-standard-2",
            self_hosted: opts[:self_hosted],
            name: task_job.name,
            index: task_job.index,
            original_job_id: opts[:original_job_id] || ""
          )
      )
    end)
  end

  defp entries do
    t0 = @t0 * 1000

    [
      %{"type" => "meta", "t" => t0, "ncpu" => 2, "mem_total" => 8_589_934_592},
      %{"type" => "cmd_started", "t" => t0, "ci" => 1, "text" => "make test"},
      %{"type" => "cmd_finished", "t" => t0 + 20_000, "ci" => 1, "exit" => 0, "dur_ms" => 20_000},
      %{"type" => "job_finished", "t" => t0 + 20_000}
    ] ++
      for i <- 1..10 do
        %{
          "type" => "s",
          "t" => t0 + 2000 * i,
          "ci" => 1,
          "cpu" => 50.0,
          "st" => 7.5,
          "mem" => 1_000_000,
          "dr" => 0
        }
        |> Map.merge(%{"dw" => 0, "rx" => 10, "tx" => 10, "peers" => 99})
      end
  end

  defp metrics_ok(org_id, job_id, state \\ "finished") do
    fn _url, _headers, _opts ->
      body = %{
        "job_id" => job_id,
        "org_id" => org_id,
        "state" => state,
        "cursor" => "1795644785000-0",
        "entries" => entries()
      }

      {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(body)}}
    end
  end

  defp metrics_status(code),
    do: fn _u, _h, _o -> {:ok, %HTTPoison.Response{status_code: code, body: ""}} end

  # The conn the pipeline partial renders job boxes with: org plus the viewer's project permissions.
  defp box_conn(org_id, project_view?) do
    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.assign(:organization_id, org_id)
    |> Plug.Conn.assign(:permissions, %{"project.view" => project_view?})
  end

  defp enable(org_id), do: Support.Stubs.Feature.enable_feature(org_id, :job_resource_metrics)
  defp disable(org_id), do: Support.Stubs.Feature.disable_feature(org_id, :job_resource_metrics)

  describe "with the feature off" do
    setup %{org_id: org_id} do
      disable(org_id)
      :ok
    end

    test "every endpoint answers 404 and the metrics service is never called", %{
      conn: conn,
      job: job
    } do
      with_mock HTTPoison, get: fn _u, _h, _o -> raise "must not be called" end do
        for path <- [
              "/jobs/#{job.id}/resources",
              "/jobs/#{job.id}/resources/data.json",
              "/jobs/#{job.id}/resources/summary.json"
            ] do
          assert conn |> get(path) |> response(404)
        end

        assert_not_called(HTTPoison.get(:_, :_, :_))
      end
    end

    test "the job page has no Resources tab", %{conn: conn, job: job} do
      html = conn |> get("/jobs/#{job.id}") |> html_response(200)
      refute html =~ "/jobs/#{job.id}/resources"
    end

    test "job boxes carry no resources marker", %{org_id: org_id} do
      assert FrontWeb.PipelineView.job_resources_data(%{id: "job-1"}, box_conn(org_id, true)) ==
               []

      assert FrontWeb.PipelineView.job_resources_data(%{id: "job-1"}, box_conn(org_id, false)) ==
               []
    end

    test "the workflow page has no side bar marker", %{conn: conn, workflow: workflow} do
      html = conn |> get("/workflows/#{workflow.id}") |> html_response(200)
      refute html =~ "job-resource-metrics"
    end
  end

  describe "with the feature on but no service configured" do
    test "404 and no tab", %{conn: conn, job: job, org_id: org_id} do
      enable(org_id)
      Application.delete_env(:front, :job_metrics_url)

      with_mock HTTPoison, get: fn _u, _h, _o -> raise "must not be called" end do
        assert conn |> get("/jobs/#{job.id}/resources/summary.json") |> response(404)
        refute conn |> get("/jobs/#{job.id}") |> html_response(200) =~ "/jobs/#{job.id}/resources"
        assert_not_called(HTTPoison.get(:_, :_, :_))
      end
    end
  end

  describe "authorization" do
    setup %{org_id: org_id} do
      enable(org_id)
      user = DB.first(:users)
      Support.Stubs.PermissionPatrol.remove_all_permissions()
      Support.Stubs.PermissionPatrol.allow_everything_except(org_id, user.id, "project.view")
      :ok
    end

    test "without project.view every route answers 404 and the metrics service is never called",
         %{conn: conn, job: job} do
      with_mock HTTPoison, get: fn _u, _h, _o -> raise "must not be called" end do
        for path <- [
              "/jobs/#{job.id}/resources",
              "/jobs/#{job.id}/resources/data.json",
              "/jobs/#{job.id}/resources/data.json?since=c-1",
              "/jobs/#{job.id}/resources/summary.json"
            ] do
          assert conn |> get(path) |> response(404)
        end

        assert_not_called(HTTPoison.get(:_, :_, :_))
      end
    end
  end

  describe "who sees the tab and the side bar" do
    setup %{org_id: org_id} do
      enable(org_id)
      :ok
    end

    defp guest_on_public_project do
      Support.Stubs.Project.switch_project_visibility(DB.first(:projects), "public")
      Support.Stubs.PermissionPatrol.remove_all_permissions()
    end

    defp job_page(conn, job), do: conn |> get("/jobs/#{job.id}") |> html_response(200)

    defp workflow_page(conn, workflow),
      do: conn |> get("/workflows/#{workflow.id}") |> html_response(200)

    test "a guest on a public project gets no tab, no side bar marker and no icon targets",
         %{conn: conn, job: job, workflow: workflow, org_id: org_id} do
      guest_on_public_project()

      conn = get(conn, "/jobs/#{job.id}")
      assert conn.assigns.authorization == :guest
      refute html_response(conn, 200) =~ "/jobs/#{job.id}/resources"

      refute workflow_page(recycle(conn), workflow) =~ "job-resource-metrics"

      assert FrontWeb.PipelineView.job_resources_data(%{id: "job-1"}, box_conn(org_id, false)) ==
               []
    end

    test "a member with project.view gets the tab, the side bar marker and icon targets",
         %{conn: conn, job: job, workflow: workflow, org_id: org_id} do
      assert job_page(conn, job) =~ "/jobs/#{job.id}/resources"
      assert workflow_page(conn, workflow) =~ ~s(id="job-resource-metrics")

      assert FrontWeb.PipelineView.job_resources_data(%{id: "job-1"}, box_conn(org_id, true)) ==
               [job_resources_id: "job-1"]
    end

    test "with the feature off neither a member nor a guest sees them",
         %{conn: conn, job: job, workflow: workflow, org_id: org_id} do
      disable(org_id)

      refute job_page(conn, job) =~ "/jobs/#{job.id}/resources"
      refute workflow_page(conn, workflow) =~ "job-resource-metrics"

      guest_on_public_project()
      refute job_page(conn, job) =~ "/jobs/#{job.id}/resources"
      refute workflow_page(conn, workflow) =~ "job-resource-metrics"

      for project_view? <- [true, false] do
        assert FrontWeb.PipelineView.job_resources_data(
                 %{id: "job-1"},
                 box_conn(org_id, project_view?)
               ) == []
      end
    end
  end

  describe "a job that finished while the service still says running" do
    setup %{org_id: org_id} do
      enable(org_id)
      :ok
    end

    defp paths(job) do
      [
        "/jobs/#{job.id}/resources/data.json",
        "/jobs/#{job.id}/resources/data.json?since=c-1",
        "/jobs/#{job.id}/resources/summary.json"
      ]
    end

    test "past the grace period every JSON route answers running: false",
         %{conn: conn, job: job, org_id: org_id} do
      stub_job_describe(
        state: :FINISHED,
        self_hosted: false,
        finished_at: System.os_time(:second) - 3600
      )

      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "running") do
        for path <- paths(job) do
          data = conn |> get(path) |> json_response(200)
          assert data["running"] == false, path
          refute data["mode"] == "live", path
        end

        html = conn |> get("/jobs/#{job.id}/resources") |> html_response(200)
        refute html =~ ~s("mode":"live")
        assert html =~ ~s("running":false)
      end
    end

    test "within the grace period the service's value is used",
         %{conn: conn, job: job, org_id: org_id} do
      stub_job_describe(
        state: :FINISHED,
        self_hosted: false,
        finished_at: System.os_time(:second) - 5
      )

      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "running") do
        for path <- paths(job) do
          assert conn |> get(path) |> json_response(200) |> Map.fetch!("running") == true, path
        end
      end
    end

    test "a running job is unchanged", %{conn: conn, job: job, org_id: org_id} do
      stub_job_describe(state: :STARTED, self_hosted: false)

      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "running") do
        for path <- paths(job) do
          assert conn |> get(path) |> json_response(200) |> Map.fetch!("running") == true, path
        end
      end
    end

    test "a finished job the service also reports finished stays not running",
         %{conn: conn, job: job, org_id: org_id} do
      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "finished") do
        for path <- paths(job) do
          assert conn |> get(path) |> json_response(200) |> Map.fetch!("running") == false, path
        end
      end
    end
  end

  describe "with the feature on" do
    setup %{org_id: org_id} do
      enable(org_id)
      :ok
    end

    test "the job page shows the Resources tab", %{conn: conn, job: job} do
      html = conn |> get("/jobs/#{job.id}") |> html_response(200)
      assert html =~ "/jobs/#{job.id}/resources"
    end

    test "job boxes carry the resources marker, reused jobs point at the original job",
         %{org_id: org_id} do
      conn = box_conn(org_id, true)

      assert FrontWeb.PipelineView.job_resources_data(%{id: "job-1"}, conn) ==
               [job_resources_id: "job-1"]

      assert FrontWeb.PipelineView.job_resources_data(
               %{id: "job-2", original_job_id: "job-1"},
               conn
             ) == [job_resources_id: "job-1"]
    end

    test "the workflow page carries the side bar marker", %{conn: conn, workflow: workflow} do
      html = conn |> get("/workflows/#{workflow.id}") |> html_response(200)
      assert html =~ ~s(id="job-resource-metrics")
    end

    test "show renders the analysis for the job, scoped to the organization",
         %{conn: conn, job: job, org_id: org_id} do
      with_mock HTTPoison, get: metrics_ok(org_id, job.id) do
        html = conn |> get("/jobs/#{job.id}/resources") |> html_response(200)

        assert html =~ ~s("mode":"analysis")
        assert html =~ "make test"
        refute html =~ "peers"

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{job.id}/metrics?org_id=#{org_id}&points=600",
            :_,
            :_
          )
        )
      end
    end

    test "data.json for a finished job returns the analysis", %{
      conn: conn,
      job: job,
      org_id: org_id
    } do
      with_mock HTTPoison, get: metrics_ok(org_id, job.id) do
        data = conn |> get("/jobs/#{job.id}/resources/data.json") |> json_response(200)

        assert data["mode"] == "analysis"
        assert data["running"] == false
        assert [%{"text" => "make test"}] = data["analysis"]["commands"]
        refute Map.has_key?(data["analysis"]["series"], "st")
      end
    end

    test "data.json for a running job returns the stripped entries and the cursor",
         %{conn: conn, job: job, org_id: org_id} do
      stub_job_describe(state: :STARTED, self_hosted: false)

      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "running") do
        data = conn |> get("/jobs/#{job.id}/resources/data.json") |> json_response(200)

        assert data["mode"] == "live"
        assert data["running"] == true
        assert data["cursor"] == "1795644785000-0"
        assert data["job"]["started_ms"] == @t0 * 1000
        assert Enum.any?(data["entries"], &(&1["type"] == "cmd_started"))
        refute Enum.any?(data["entries"], &Map.has_key?(&1, "st"))
        refute Enum.any?(data["entries"], &Map.has_key?(&1, "peers"))
      end
    end

    test "data.json with since passes the cursor through and returns only the delta",
         %{conn: conn, job: job, org_id: org_id} do
      stub_job_describe(state: :STARTED, self_hosted: false)

      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "running") do
        data =
          conn
          |> get("/jobs/#{job.id}/resources/data.json?since=1795644780000-3")
          |> json_response(200)

        assert data["mode"] == "delta"
        assert data["running"] == true
        assert data["cursor"] == "1795644785000-0"
        assert data["more"] == false
        refute Map.has_key?(data, "analysis")

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{job.id}/metrics?org_id=#{org_id}&since=1795644780000-3",
            :_,
            :_
          )
        )
      end
    end

    test "data.json with since on a finished job says it is no longer running",
         %{conn: conn, job: job, org_id: org_id} do
      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "finished") do
        data = conn |> get("/jobs/#{job.id}/resources/data.json?since=c-1") |> json_response(200)
        assert data["mode"] == "delta"
        assert data["running"] == false
      end
    end

    test "data.json rejects a malformed cursor without calling the service", %{
      conn: conn,
      job: job
    } do
      with_mock HTTPoison, get: fn _u, _h, _o -> raise "must not be called" end do
        assert conn
               |> get(
                 "/jobs/#{job.id}/resources/data.json?since=" <> URI.encode_www_form("a&org_id=x")
               )
               |> json_response(400)

        assert_not_called(HTTPoison.get(:_, :_, :_))
      end
    end

    test "data.json with since answers 503 when the service is down", %{conn: conn, job: job} do
      with_mock HTTPoison, get: metrics_status(500) do
        assert %{"mode" => "unavailable"} =
                 conn
                 |> get("/jobs/#{job.id}/resources/data.json?since=c-1")
                 |> json_response(503)
      end
    end

    # What the page's fetch() sends: no Accept of its own (fetch default */*), same-origin cors.
    test "poll and side bar requests with the browser's fetch headers return 200 JSON",
         %{conn: conn, job: job, org_id: org_id} do
      browser =
        conn
        |> put_req_header("accept", "*/*")
        |> put_req_header("sec-fetch-mode", "cors")
        |> put_req_header("sec-fetch-site", "same-origin")
        |> put_req_header("referer", "http://localhost/jobs/#{job.id}/resources")

      stub_job_describe(state: :STARTED, self_hosted: false)

      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "running") do
        for path <- [
              "/jobs/#{job.id}/resources/data.json",
              "/jobs/#{job.id}/resources/data.json?since=1795644780000-3",
              "/jobs/#{job.id}/resources/summary.json"
            ] do
          resp = get(browser, path)
          assert resp.status == 200
          assert [ct | _] = get_resp_header(resp, "content-type")
          assert ct =~ "application/json"
        end
      end
    end

    # The browser pipeline only accepts html; the client therefore never asks for JSON
    # explicitly. This documents why (and fails if the pipeline changes).
    test "an explicit Accept: application/json is refused by the browser pipeline",
         %{conn: conn, job: job} do
      assert_error_sent(406, fn ->
        conn
        |> put_req_header("accept", "application/json")
        |> get("/jobs/#{job.id}/resources/data.json")
      end)
    end

    test "a running job's page carries the more flag for the browser to follow",
         %{conn: conn, job: job, org_id: org_id} do
      stub_job_describe(state: :STARTED, self_hosted: false)

      get = fn _u, _h, _o ->
        body = %{
          "job_id" => job.id,
          "org_id" => org_id,
          "state" => "running",
          "cursor" => "5-0",
          "more" => true,
          "entries" => entries()
        }

        {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(body)}}
      end

      with_mock HTTPoison, get: get do
        data = conn |> get("/jobs/#{job.id}/resources/data.json") |> json_response(200)
        assert data["mode"] == "live" and data["more"] == true and data["cursor"] == "5-0"
        assert length(call_history(HTTPoison)) == 1
      end
    end

    test "a finished job read only in part is shown as truncated",
         %{conn: conn, job: job, org_id: org_id} do
      get = fn _u, _h, _o ->
        body = %{
          "job_id" => job.id,
          "org_id" => org_id,
          "state" => "finished",
          "cursor" => "a1",
          "more" => true,
          "entries" => entries()
        }

        {:ok, %HTTPoison.Response{status_code: 200, body: Jason.encode!(body)}}
      end

      with_mock HTTPoison, get: get do
        data = conn |> get("/jobs/#{job.id}/resources/data.json") |> json_response(200)
        assert data["mode"] == "analysis"
        assert data["analysis"]["truncated"] == true
        summary = conn |> get("/jobs/#{job.id}/resources/summary.json") |> json_response(200)
        assert summary["summary"]["truncated"] == true
      end
    end

    test "summary.json for a running job returns the live payload", %{
      conn: conn,
      job: job,
      org_id: org_id
    } do
      stub_job_describe(state: :STARTED, self_hosted: false)

      with_mock HTTPoison, get: metrics_ok(org_id, job.id, "running") do
        data = conn |> get("/jobs/#{job.id}/resources/summary.json") |> json_response(200)
        assert data["mode"] == "live"
        assert data["cursor"] == "1795644785000-0"
        assert data["job_id"] == job.id
      end
    end

    test "summary.json returns the compact summary", %{conn: conn, job: job, org_id: org_id} do
      with_mock HTTPoison, get: metrics_ok(org_id, job.id) do
        data = conn |> get("/jobs/#{job.id}/resources/summary.json") |> json_response(200)

        assert data["mode"] == "ok"
        assert data["detail_url"] == "/jobs/#{job.id}/resources"
        assert data["summary"]["job"]["machine_type"] == "f1-standard-2"
      end
    end

    test "data for another organization is never shown", %{conn: conn, job: job} do
      with_mock HTTPoison, get: metrics_ok("another-org", job.id) do
        assert %{"mode" => "none"} =
                 conn |> get("/jobs/#{job.id}/resources/summary.json") |> json_response(200)

        html = conn |> get("/jobs/#{job.id}/resources") |> html_response(200)
        refute html =~ "make test"
      end
    end

    test "no metrics: empty state", %{conn: conn, job: job} do
      with_mock HTTPoison, get: metrics_status(404) do
        assert %{"mode" => "none"} =
                 conn |> get("/jobs/#{job.id}/resources/data.json") |> json_response(200)

        assert %{"mode" => "none"} =
                 conn |> get("/jobs/#{job.id}/resources/summary.json") |> json_response(200)
      end
    end

    test "service down: graceful empty state, page still renders", %{conn: conn, job: job} do
      with_mock HTTPoison,
        get: fn _u, _h, _o -> {:error, %HTTPoison.Error{reason: :econnrefused}} end do
        html = conn |> get("/jobs/#{job.id}/resources") |> html_response(200)
        assert html =~ ~s("mode":"unavailable")

        assert %{"mode" => "unavailable"} =
                 conn |> get("/jobs/#{job.id}/resources/summary.json") |> json_response(200)
      end

      with_mock HTTPoison, get: metrics_status(500) do
        assert %{"mode" => "unavailable"} =
                 conn |> get("/jobs/#{job.id}/resources/data.json") |> json_response(503)
      end
    end

    test "a reused job reads the metrics of the job that ran", %{
      conn: conn,
      job: job,
      org_id: org_id
    } do
      source_id = Ecto.UUID.generate()
      stub_job_describe(state: :FINISHED, self_hosted: false, original_job_id: source_id)

      with_mock HTTPoison, get: metrics_ok(org_id, source_id) do
        assert conn |> get("/jobs/#{job.id}/resources") |> html_response(200) =~ "make test"

        assert conn
               |> get("/jobs/#{job.id}/resources/data.json")
               |> json_response(200)
               |> Map.fetch!("mode") == "analysis"

        assert conn
               |> get("/jobs/#{job.id}/resources/summary.json")
               |> json_response(200)
               |> Map.fetch!("mode") == "ok"

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{source_id}/metrics?org_id=#{org_id}&points=600",
            :_,
            :_
          )
        )

        refute Enum.any?(call_history(HTTPoison), fn {_, {_, :get, [url | _]}, _} ->
                 url =~ job.id
               end)
      end
    end

    test "a job that ran reads its own metrics", %{conn: conn, job: job, org_id: org_id} do
      with_mock HTTPoison, get: metrics_ok(org_id, job.id) do
        assert conn
               |> get("/jobs/#{job.id}/resources/summary.json")
               |> json_response(200)
               |> Map.fetch!("mode") == "ok"

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{job.id}/metrics?org_id=#{org_id}&points=600",
            :_,
            :_
          )
        )
      end
    end

    test "self-hosted jobs skip the metrics service", %{conn: conn, job: job} do
      stub_job_describe(state: :FINISHED, self_hosted: true)

      with_mock HTTPoison, get: fn _u, _h, _o -> raise "must not be called" end do
        assert %{"mode" => "none"} =
                 conn |> get("/jobs/#{job.id}/resources/summary.json") |> json_response(200)

        assert_not_called(HTTPoison.get(:_, :_, :_))
      end
    end
  end
end
