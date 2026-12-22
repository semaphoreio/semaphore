defmodule FrontWeb.JobControllerTest do
  use FrontWeb.ConnCase

  alias Support.Stubs.DB
  alias InternalApi.ServerFarm.Job.DescribeResponse
  alias InternalApi.ServerFarm.Job.Job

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

    task = DB.first(:tasks)
    job = Support.Stubs.Task.create_job(task, id: "job-id")
    debug_job = Support.Stubs.Task.create_job(task, id: "debug-job-id")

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
            timeline: Job.Timeline.new(),
            state: Job.State.value(:STARTED),
            machine_type: "e1-standard-2",
            self_hosted: false,
            name: task_job.name,
            index: task_job.index,
            is_debug_job: task_job.id == debug_job.id
          )
      )
    end)

    {:ok,
     %{
       conn: conn,
       job: job,
       debug_job: debug_job,
       task: task
     }}
  end

  describe "show" do
    test "displays job details", %{conn: conn, job: job} do
      conn = get(conn, job_path(conn, :show, job.id))
      html = html_response(conn, 200)
      refute html =~ "Reused job"
    end

    test "header timestamps the job itself, not the workflow it came from",
         %{conn: conn, job: job} do
      # 2026-09-09T10:01:30Z. Every promotion of a workflow shares the workflow's
      # created_at, so anchoring the header on it says nothing about this job.
      started_at = 1_788_948_090

      GrpcMock.stub(InternalJobMock, :describe, fn req, _ ->
        found = DB.find(:jobs, req.job_id)
        task = DB.find(:tasks, found.task_id)
        task_job = found |> DB.extract(:api_model)

        DescribeResponse.new(
          status:
            InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          job:
            Job.new(
              id: task_job.id,
              project_id: task.project_id,
              branch_id: task.branch_id,
              hook_id: task.api_model.hook_id,
              ppl_id: task.api_model.ppl_id,
              timeline:
                Job.Timeline.new(
                  started_at: Google.Protobuf.Timestamp.new(seconds: started_at),
                  finished_at: Google.Protobuf.Timestamp.new(seconds: started_at + 19)
                ),
              state: Job.State.value(:FINISHED),
              machine_type: "e1-standard-2",
              self_hosted: false,
              name: task_job.name,
              index: task_job.index,
              is_debug_job: false
            )
        )
      end)

      html = conn |> get(job_path(conn, :show, job.id)) |> html_response(200)

      assert html =~ ~s(started <time-ago datetime="2026-09-09T10:01:30Z")
    end

    test "falls back to the job's creation time when it never started",
         %{conn: conn, job: job} do
      created_at = 1_788_948_084

      GrpcMock.stub(InternalJobMock, :describe, fn req, _ ->
        found = DB.find(:jobs, req.job_id)
        task = DB.find(:tasks, found.task_id)
        task_job = found |> DB.extract(:api_model)

        DescribeResponse.new(
          status:
            InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          job:
            Job.new(
              id: task_job.id,
              project_id: task.project_id,
              branch_id: task.branch_id,
              hook_id: task.api_model.hook_id,
              ppl_id: task.api_model.ppl_id,
              timeline:
                Job.Timeline.new(created_at: Google.Protobuf.Timestamp.new(seconds: created_at)),
              state: Job.State.value(:PENDING),
              machine_type: "e1-standard-2",
              self_hosted: false,
              name: task_job.name,
              index: task_job.index,
              is_debug_job: false
            )
        )
      end)

      html = conn |> get(job_path(conn, :show, job.id)) |> html_response(200)

      assert html =~ ~s(created <time-ago datetime="2026-09-09T10:01:24Z")
    end

    test "redirects when accessing debug job", %{conn: conn, debug_job: debug_job, task: task} do
      conn = get(conn, job_path(conn, :show, debug_job.id))
      assert redirected_to(conn) == project_path(conn, :show, task.project_id)
      assert get_flash(conn, :alert) == "Debug job cannot be accessed."
    end

    test "returns 404 when job doesn't exist", %{conn: conn} do
      conn = get(conn, job_path(conn, :show, "non-existent-job"))
      assert html_response(conn, 404) =~ "404"
    end
  end

  describe "show for a reused job" do
    test "renders the reused-job banner linking to the original", %{conn: conn, job: job} do
      original_job_id = UUID.uuid4()

      GrpcMock.stub(InternalJobMock, :describe, fn req, _ ->
        job = DB.find(:jobs, req.job_id)
        task = DB.find(:tasks, job.task_id)
        task_job = job |> DB.extract(:api_model)

        DescribeResponse.new(
          status:
            InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          job:
            Job.new(
              id: task_job.id,
              project_id: task.project_id,
              branch_id: task.branch_id,
              hook_id: task.api_model.hook_id,
              ppl_id: task.api_model.ppl_id,
              timeline: Job.Timeline.new(),
              state: Job.State.value(:FINISHED),
              result: Job.Result.value(:PASSED),
              machine_type: "e1-standard-2",
              self_hosted: false,
              name: task_job.name,
              index: task_job.index,
              original_job_id: original_job_id
            )
        )
      end)

      conn = get(conn, job_path(conn, :show, job.id))
      html = html_response(conn, 200)

      assert html =~ "Reused job"
      assert html =~ "/jobs/#{original_job_id}"
    end

    test "fetches plain logs from the original job", %{conn: conn, job: job} do
      original_job_id = "9e0a1b2c-3d4e-4f5a-8b6c-7d8e9f0a1b2c"

      GrpcMock.stub(InternalJobMock, :describe, fn req, _ ->
        job = DB.find(:jobs, req.job_id)
        task = DB.find(:tasks, job.task_id)
        task_job = job |> DB.extract(:api_model)
        ts = Google.Protobuf.Timestamp.new(seconds: 1_739_285_890)

        DescribeResponse.new(
          status:
            InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          job:
            Job.new(
              id: task_job.id,
              project_id: task.project_id,
              branch_id: task.branch_id,
              hook_id: task.api_model.hook_id,
              ppl_id: task.api_model.ppl_id,
              timeline: Job.Timeline.new(created_at: ts, started_at: ts, finished_at: ts),
              state: Job.State.value(:FINISHED),
              result: Job.Result.value(:PASSED),
              machine_type: "e1-standard-2",
              self_hosted: false,
              name: task_job.name,
              index: task_job.index,
              original_job_id: original_job_id
            )
        )
      end)

      conn = get(conn, job_path(conn, :plain_logs, job.id))

      assert text_response(conn, 200) =~ "log-of-the-original-job"
    end
  end

  describe "SSH debug and attach permission" do
    setup do
      Cacheman.clear(:front)
      :ok
    end

    test "a debug permission granted after a denial shows up once the denial expires",
         %{conn: conn, job: job} do
      stub_finished_job()
      stub_can_debug(false)

      assert conn |> get(job_path(conn, :status, job.id)) |> html_response(200) =~
               "Debugging is disabled for this job"

      stub_can_debug(true)
      Process.sleep(200)

      assert conn |> get(job_path(conn, :status, job.id)) |> html_response(200) =~
               "sem debug job #{job.id}"
    end

    test "a granted debug permission is served from the cache", %{conn: conn, job: job} do
      stub_finished_job()
      stub_can_debug(true)

      assert conn |> get(job_path(conn, :status, job.id)) |> html_response(200) =~
               "sem debug job #{job.id}"

      stub_can_debug(false)

      assert conn |> get(job_path(conn, :status, job.id)) |> html_response(200) =~
               "sem debug job #{job.id}"
    end

    test "attach permission is cached per user", %{conn: conn, job: job} do
      allowed_user = DB.first(:users)
      denied_user = Support.Stubs.User.create(id: UUID.uuid4())
      organization = DB.first(:organizations)
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, denied_user.id)

      GrpcMock.stub(InternalJobMock, :can_attach, fn req, _ ->
        InternalApi.ServerFarm.Job.CanAttachResponse.new(allowed: req.user_id == allowed_user.id)
      end)

      assert conn |> get(job_path(conn, :status, job.id)) |> html_response(200) =~
               "sem attach #{job.id}"

      assert conn
             |> put_req_header("x-semaphore-user-id", denied_user.id)
             |> get(job_path(conn, :status, job.id))
             |> html_response(200) =~ "Attaching is disabled for this job"
    end

    test "a failed debug permission check shows debugging as disabled", %{conn: conn, job: job} do
      stub_finished_job()

      GrpcMock.stub(InternalJobMock, :can_debug, fn _, _ ->
        raise GRPC.RPCError, status: GRPC.Status.internal(), message: "internal"
      end)

      assert conn |> get(job_path(conn, :show, job.id)) |> html_response(200) =~
               "Debugging is disabled for this job"

      Cacheman.clear(:front)

      assert conn |> get(job_path(conn, :status, job.id)) |> html_response(200) =~
               "Debugging is disabled for this job"
    end
  end

  describe "show with special characters in the job name and failure message" do
    setup %{task: task, job: job} do
      Support.Stubs.Artifacthub.create(job.id,
        scope: "jobs",
        path: "agent/job_logs.txt",
        url: "https://artifacts.example.com/<b>z</b>"
      )

      GrpcMock.stub(InternalJobMock, :describe, fn req, _ ->
        found = DB.find(:jobs, req.job_id)
        task_job = found |> DB.extract(:api_model)

        DescribeResponse.new(
          status:
            InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          job:
            Job.new(
              id: task_job.id,
              project_id: task.project_id,
              branch_id: task.branch_id,
              hook_id: task.api_model.hook_id,
              ppl_id: task.api_model.ppl_id,
              timeline: Job.Timeline.new(),
              state: Job.State.value(:FINISHED),
              result: Job.Result.value(:FAILED),
              failure_reason: "Secret <b>x</b> not found",
              machine_type: "e1-standard-2",
              self_hosted: false,
              name: "<b>y</b>",
              index: task_job.index,
              is_debug_job: false
            )
        )
      end)

      %{project: DB.find(:projects, task.project_id)}
    end

    test "members get the failure message encoded", %{conn: conn, job: job} do
      html = conn |> get(job_path(conn, :show, job.id)) |> html_response(200)

      assert html =~
               ~s|"Secret \\u003Cb\\u003Ex\\u003C/b\\u003E not found"|

      assert html =~ ~s|"https://artifacts.example.com/\\u003Cb\\u003Ez\\u003C/b\\u003E"|
      refute html =~ "<b>x</b>"
      refute html =~ "<b>y</b>"
      refute html =~ "<b>z</b>"
    end

    test "guests get the failure message and the job name encoded", %{
      conn: conn,
      job: job,
      project: project
    } do
      Support.Stubs.Project.switch_project_visibility(project, "public")
      Support.Stubs.PermissionPatrol.remove_all_permissions()

      conn = get(conn, job_path(conn, :show, job.id))
      html = html_response(conn, 200)

      assert conn.assigns.authorization == :guest

      assert html =~
               ~s|"Secret \\u003Cb\\u003Ex\\u003C/b\\u003E not found"|

      assert html =~ "&lt;b&gt;y&lt;/b&gt; logs"
      assert html =~ ~s|"https://artifacts.example.com/\\u003Cb\\u003Ez\\u003C/b\\u003E"|
      refute html =~ "<b>x</b>"
      refute html =~ "<b>y</b>"
      refute html =~ "<b>z</b>"
    end
  end

  describe "status_badge" do
    test "renders badge", %{conn: conn, job: job} do
      conn = get(conn, job_path(conn, :status_badge, job.id))

      assert html_response(conn, 200) ==
               "<div\n  class=\"flex mt1\"\n  data-poll-background\n  data-poll-state=\"poll\"\n  data-poll-href=\"/jobs/job-id/status_badge\"\n>\n  <span class=\"bg-indigo white br1 ph2\">\nRunning\n  </span>\n</div>\n"
    end
  end

  defp stub_can_debug(allowed) do
    GrpcMock.stub(InternalJobMock, :can_debug, fn _, _ ->
      InternalApi.ServerFarm.Job.CanDebugResponse.new(allowed: allowed)
    end)
  end

  defp stub_finished_job do
    GrpcMock.stub(InternalJobMock, :describe, fn req, _ ->
      found = DB.find(:jobs, req.job_id)
      task = DB.find(:tasks, found.task_id)
      task_job = found |> DB.extract(:api_model)

      DescribeResponse.new(
        status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
        job:
          Job.new(
            id: task_job.id,
            project_id: task.project_id,
            branch_id: task.branch_id,
            hook_id: task.api_model.hook_id,
            ppl_id: task.api_model.ppl_id,
            timeline: Job.Timeline.new(),
            state: Job.State.value(:FINISHED),
            result: Job.Result.value(:PASSED),
            machine_type: "e1-standard-2",
            self_hosted: false,
            name: task_job.name,
            index: task_job.index,
            is_debug_job: false
          )
      )
    end)
  end
end
