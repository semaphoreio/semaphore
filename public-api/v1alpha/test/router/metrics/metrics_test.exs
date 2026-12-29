defmodule PipelinesAPI.Metrics.FakeService do
  @moduledoc false
  # Stands in for the internal metrics service: records every request and
  # answers with the response set for the test.
  use Plug.Router

  plug(:match)
  plug(:dispatch)

  def start_link do
    Agent.start_link(fn -> %{requests: [], response: {200, ~s({"ok":true}), []}} end,
      name: __MODULE__
    )
  end

  def respond_with(status, body, headers \\ []),
    do: Agent.update(__MODULE__, &Map.put(&1, :response, {status, body, headers}))

  def requests, do: Agent.get(__MODULE__, &Enum.reverse(&1.requests))

  match _ do
    conn = Plug.Conn.fetch_query_params(conn)

    Agent.update(__MODULE__, fn s ->
      %{s | requests: [%{path: conn.request_path, query: conn.query_string} | s.requests]}
    end)

    {status, body, headers} = Agent.get(__MODULE__, & &1.response)

    headers
    |> Enum.reduce(conn, fn {k, v}, c -> Plug.Conn.put_resp_header(c, k, v) end)
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(status, body)
  end
end

defmodule PipelinesAPI.Metrics.RouterTest do
  use ExUnit.Case

  alias PipelinesAPI.Metrics.FakeService
  alias Support.Stubs.{Job, Pipeline, Workflow}

  @port 4099
  @url "http://localhost:#{@port}"

  setup do
    Support.Stubs.reset()
    Support.Stubs.grant_all_permissions()
    Cachex.clear(:project_api_cache)

    start_supervised!(%{id: :fake_metrics_state, start: {FakeService, :start_link, []}})

    start_supervised!(
      {Plug.Cowboy, scheme: :http, plug: FakeService, options: [port: @port]},
      id: :fake_metrics
    )

    System.put_env("JOB_METRICS_API_URL", @url)
    on_exit(fn -> System.delete_env("JOB_METRICS_API_URL") end)

    org = Support.Stubs.Organization.create_default()
    Support.Stubs.Feature.set_org_defaults(org.id)
    Support.Stubs.Feature.enable_feature(org.id, :job_resource_metrics)
    user = Support.Stubs.User.create_default()
    project = Support.Stubs.Project.create(org, user)
    {job, pipeline} = job_in(project)

    other_org = Support.Stubs.Organization.create(name: "RT2", org_username: "rt2")
    other_project = Support.Stubs.Project.create(other_org, user, name: "other-project")
    {other_job, other_pipeline} = job_in(other_project)

    %{
      org: org,
      user: user,
      project: project,
      job: job,
      pipeline: pipeline,
      other_project: other_project,
      other_job: other_job,
      other_pipeline: other_pipeline
    }
  end

  defp job_in(project) do
    build_req_id = UUID.uuid4()
    hook = %{id: UUID.uuid4(), project_id: project.id, branch_id: UUID.uuid4()}
    workflow = Workflow.create(hook, UUID.uuid4(), organization_id: project.org_id)
    pipeline = Pipeline.create_initial(workflow)

    Pipeline.add_block(pipeline, %{
      name: "Block #1",
      dependencies: [],
      job_names: ["First job"],
      build_req_id: build_req_id
    })

    job = Job.create(pipeline.id, build_req_id, project_id: project.id)
    {job.api_model, pipeline.api_model}
  end

  defp get(path, ctx, query \\ %{}) do
    q = if map_size(query) == 0, do: "", else: "?" <> URI.encode_query(query)

    {:ok, %{status_code: status, body: body, headers: headers}} =
      HTTPoison.get("localhost:4004" <> path <> q, [
        {"x-semaphore-user-id", ctx.user.id},
        {"x-semaphore-org-id", ctx.org.id}
      ])

    {status, body, headers}
  end

  defp forwarded do
    FakeService.requests()
    |> Enum.map(fn r -> {r.path, URI.decode_query(r.query)} end)
  end

  defp deny_project_view do
    GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
      InternalApi.RBAC.ListUserPermissionsResponse.new(
        permissions: Support.Stubs.all_permissions_except("project.view")
      )
    end)
  end

  describe "GET /metrics/jobs/:job_id" do
    test "own job: calls the service with the caller's org and allowed params only", ctx do
      FakeService.respond_with(200, ~s({"job_id":"#{ctx.job.id}","commands":[]}))

      {200, body, _} =
        get("/metrics/jobs/#{ctx.job.id}", ctx, %{
          "sort" => "duration",
          "limit" => "5",
          "org_id" => UUID.uuid4(),
          "project_id" => ctx.other_project.id
        })

      assert Poison.decode!(body) == %{"job_id" => ctx.job.id, "commands" => []}

      assert [{path, query}] = forwarded()
      assert path == "/internal/v1/metrics/jobs/#{ctx.job.id}"
      assert query == %{"org_id" => ctx.org.id, "sort" => "duration", "limit" => "5"}
    end

    test "job of another org is 404 and the service is never called", ctx do
      assert {404, _, _} = get("/metrics/jobs/#{ctx.other_job.id}", ctx)
      assert forwarded() == []
    end

    test "no project.view is 401", ctx do
      deny_project_view()
      assert {401, "Permission denied", _} = get("/metrics/jobs/#{ctx.job.id}", ctx)
      assert forwarded() == []
    end

    test "feature off is 404", ctx do
      Support.Stubs.Feature.disable_feature(ctx.org.id, :job_resource_metrics)
      Cachex.clear(:feature_provider_cache)
      assert {404, msg, _} = get("/metrics/jobs/#{ctx.job.id}", ctx)
      assert msg =~ "not enabled"
      assert forwarded() == []
    end

    test "service not configured is 404", ctx do
      System.delete_env("JOB_METRICS_API_URL")
      assert {404, "Not found", _} = get("/metrics/jobs/#{ctx.job.id}", ctx)
      assert forwarded() == []
    end

    test "unknown job is 404", ctx do
      assert {404, _, _} = get("/metrics/jobs/#{UUID.uuid4()}", ctx)
      assert forwarded() == []
    end

    test "service answers are mapped", ctx do
      path = "/metrics/jobs/#{ctx.job.id}"

      FakeService.respond_with(404, "")
      assert {404, "Not found", _} = get(path, ctx)

      FakeService.respond_with(400, ~s({"message":"limit must be 1 to 500"}))
      assert {400, "limit must be 1 to 500", _} = get(path, ctx)

      FakeService.respond_with(422, ~s({"message":"query too broad: add job_name"}))
      assert {422, "query too broad: add job_name", _} = get(path, ctx)

      FakeService.respond_with(503, "", [{"retry-after", "1"}])
      assert {429, _, headers} = get(path, ctx)
      assert {"retry-after", "1"} in Enum.map(headers, fn {k, v} -> {String.downcase(k), v} end)

      FakeService.respond_with(500, "")
      assert {500, "Internal error", _} = get(path, ctx)
    end

    test "service unreachable is 500", ctx do
      System.put_env("JOB_METRICS_API_URL", "http://localhost:1")
      assert {500, "Internal error", _} = get("/metrics/jobs/#{ctx.job.id}", ctx)
    end
  end

  describe "GET /metrics/jobs/:job_id/series" do
    test "own job: points passed on", ctx do
      {200, _, _} =
        get("/metrics/jobs/#{ctx.job.id}/series", ctx, %{"points" => "60", "sort" => "x"})

      assert [{"/internal/v1/metrics/jobs/" <> rest, query}] = forwarded()
      assert rest == ctx.job.id <> "/series"
      assert query == %{"org_id" => ctx.org.id, "points" => "60"}
    end

    test "job of another org is 404", ctx do
      assert {404, _, _} = get("/metrics/jobs/#{ctx.other_job.id}/series", ctx)
      assert forwarded() == []
    end
  end

  describe "GET /metrics/pipelines/:pipeline_id" do
    test "own pipeline", ctx do
      {200, _, _} =
        get("/metrics/pipelines/#{ctx.pipeline.ppl_id}", ctx, %{"sort" => "cpu_core_s"})

      assert [{path, query}] = forwarded()
      assert path == "/internal/v1/metrics/pipelines/#{ctx.pipeline.ppl_id}"
      assert query == %{"org_id" => ctx.org.id, "sort" => "cpu_core_s"}
    end

    test "an uppercase pipeline id is downcased", ctx do
      {200, _, _} = get("/metrics/pipelines/#{String.upcase(ctx.pipeline.ppl_id)}", ctx)
      assert [{path, _}] = forwarded()
      assert path == "/internal/v1/metrics/pipelines/#{ctx.pipeline.ppl_id}"
    end

    test "pipeline of another org and unknown pipeline are 404", ctx do
      assert {404, _, _} = get("/metrics/pipelines/#{ctx.other_pipeline.ppl_id}", ctx)
      assert {404, _, _} = get("/metrics/pipelines/#{UUID.uuid4()}", ctx)
      assert forwarded() == []
    end

    test "a pipeline id that is not a plain UUID never reaches the services", ctx do
      GrpcMock.stub(PipelineMock, :get_project_id, fn _, _ -> raise "must not be called" end)

      for id <- [
            ctx.pipeline.ppl_id <> "%3Forg_id%3Dx",
            "abc",
            ctx.pipeline.ppl_id <> "x"
          ] do
        assert {404, _, _} = get("/metrics/pipelines/#{id}", ctx)
      end

      assert forwarded() == []
    end

    test "no project.view is 401", ctx do
      deny_project_view()
      assert {401, _, _} = get("/metrics/pipelines/#{ctx.pipeline.ppl_id}", ctx)
      assert forwarded() == []
    end
  end

  describe "aggregates" do
    test "jobs: project by id, filters passed on, caller cannot set org or projects", ctx do
      {200, _, _} =
        get("/metrics/jobs", ctx, %{
          "project" => ctx.project.id,
          "job_name" => "tests",
          "branch" => "main",
          "group_by" => "day",
          "org_id" => UUID.uuid4(),
          "project_id" => ctx.other_project.id,
          "scope" => "org"
        })

      assert [{"/internal/v1/metrics/jobs", query}] = forwarded()

      assert query == %{
               "org_id" => ctx.org.id,
               "project_id" => ctx.project.id,
               "job_name" => "tests",
               "branch" => "main",
               "group_by" => "day"
             }
    end

    test "an uppercase project id is downcased, not looked up as a name", ctx do
      {200, _, _} = get("/metrics/jobs", ctx, %{"project" => String.upcase(ctx.project.id)})

      assert [{"/internal/v1/metrics/jobs", %{"project_id" => id}}] = forwarded()
      assert id == ctx.project.id
    end

    test "an uppercase id of another org's project is still 404", ctx do
      assert {404, _, _} =
               get("/metrics/jobs", ctx, %{"project" => String.upcase(ctx.other_project.id)})

      assert forwarded() == []
    end

    test "project by name in the caller's org", ctx do
      {200, _, _} =
        get("/metrics/usage", ctx, %{"project" => ctx.project.name, "group_by" => "machine_type"})

      assert [{"/internal/v1/metrics/usage", query}] = forwarded()

      assert query == %{
               "org_id" => ctx.org.id,
               "project_id" => ctx.project.id,
               "group_by" => "machine_type"
             }
    end

    test "commands: command filters passed on", ctx do
      {200, _, _} =
        get("/metrics/commands", ctx, %{
          "project" => ctx.project.id,
          "command" => "docker push",
          "match" => "key",
          "exit" => "nonzero",
          "job_id" => ctx.job.id
        })

      assert [{"/internal/v1/metrics/commands", query}] = forwarded()

      assert query == %{
               "org_id" => ctx.org.id,
               "project_id" => ctx.project.id,
               "command" => "docker push",
               "match" => "key",
               "exit" => "nonzero",
               "job_id" => ctx.job.id
             }
    end

    test "missing project is 400", ctx do
      for path <- ["/metrics/jobs", "/metrics/commands", "/metrics/usage"] do
        assert {400, msg, _} = get(path, ctx, %{"group_by" => "day"})
        assert msg =~ "project is required"
      end

      assert forwarded() == []
    end

    test "project of another org is 404, by id or by name", ctx do
      assert {404, _, _} = get("/metrics/jobs", ctx, %{"project" => ctx.other_project.id})
      assert {404, _, _} = get("/metrics/commands", ctx, %{"project" => ctx.other_project.name})
      assert {404, _, _} = get("/metrics/usage", ctx, %{"project" => "no-such-project"})
      assert forwarded() == []
    end

    test "no project.view is 401", ctx do
      deny_project_view()
      assert {401, _, _} = get("/metrics/jobs", ctx, %{"project" => ctx.project.id})
      assert forwarded() == []
    end

    test "feature off and service unset are 404", ctx do
      System.delete_env("JOB_METRICS_API_URL")
      assert {404, _, _} = get("/metrics/usage", ctx, %{"project" => ctx.project.id})

      System.put_env("JOB_METRICS_API_URL", @url)
      Support.Stubs.Feature.disable_feature(ctx.org.id, :job_resource_metrics)
      Cachex.clear(:feature_provider_cache)
      assert {404, _, _} = get("/metrics/commands", ctx, %{"project" => ctx.project.id})
      assert forwarded() == []
    end

    test "query too broad passes on as 422 and capacity as 429", ctx do
      FakeService.respond_with(
        422,
        ~s({"message":"query too broad: add job_name, a command or a shorter range"})
      )

      assert {422, msg, _} = get("/metrics/commands", ctx, %{"project" => ctx.project.id})
      assert msg =~ "query too broad"

      FakeService.respond_with(503, "", [{"retry-after", "1"}])
      assert {429, _, _} = get("/metrics/jobs", ctx, %{"project" => ctx.project.id})
    end
  end

  test "existing routes are unchanged by the metrics prefix", ctx do
    assert {404, "oops", _} = get("/metrics", ctx)
    assert {404, "oops", _} = get("/metrics/unknown", ctx)
  end
end
