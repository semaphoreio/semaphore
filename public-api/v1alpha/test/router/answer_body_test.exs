defmodule Router.AnswerBodyTest do
  @moduledoc """
  Pins the exact bytes of answers that carry protobuf messages: their keys, the order of the
  keys, enums as numbers, and values that were not set.
  """

  use ExUnit.Case

  import Support.Messages, only: [build: 1, build: 2]

  alias InternalApi.{Plumber, PlumberWF, RBAC, SelfHosted}

  setup do
    on_exit(fn -> Support.Stubs.reset() end)
    Support.Stubs.reset()
    Support.Stubs.build_shared_factories()
    Support.Stubs.grant_all_permissions()

    org = Support.Stubs.Organization.create_default()
    user = Support.Stubs.User.create_default()
    project = Support.Stubs.Project.create(org, user)

    {:ok, org: org, user: user, project: project}
  end

  test "GET /workflows", ctx do
    GrpcMock.stub(WorkflowMock, :list, fn _, _ ->
      workflow =
        build(PlumberWF.WorkflowDetails,
          wf_id: "w",
          triggered_by: 2,
          created_at: build(Google.Protobuf.Timestamp, seconds: 1, nanos: 2)
        )

      build(PlumberWF.ListResponse,
        status: build(InternalApi.Status),
        workflows: [workflow, build(PlumberWF.WorkflowDetails)],
        page_number: 1,
        page_size: 30,
        total_entries: 2,
        total_pages: 1
      )
    end)

    empty =
      ~s("rerun_of":"","requester_id":"","repository_id":"","project_id":"","organization_id":"",) <>
        ~s("initial_ppl_id":"","hook_id":"")

    assert get("/workflows?project_id=#{ctx.project.id}", ctx) ==
             {200,
              ~s([{"wf_id":"w","triggered_by":2,#{empty},"created_at":{"seconds":1,"nanos":2},) <>
                ~s("commit_sha":"","branch_name":"","branch_id":""},) <>
                ~s({"wf_id":"","triggered_by":0,#{empty},"created_at":null,) <>
                ~s("commit_sha":"","branch_name":"","branch_id":""}])}
  end

  test "GET /pipelines/:id/describe_topology", ctx do
    pipeline = pipeline(ctx)

    GrpcMock.stub(PipelineMock, :describe_topology, fn _, _ ->
      block = build(Plumber.DescribeTopologyResponse.Block, name: "b", jobs: ["ć", "</x>"])

      build(Plumber.DescribeTopologyResponse,
        status: build(Plumber.ResponseStatus),
        blocks: [block, build(Plumber.DescribeTopologyResponse.Block, dependencies: ["b"])]
      )
    end)

    assert get("/pipelines/#{pipeline.id}/describe_topology", ctx) ==
             {200,
              ~s([{"name":"b","jobs":["ć","</x>"],"dependencies":[]},) <>
                ~s({"name":"","jobs":[],"dependencies":["b"]}])}
  end

  test "messages inside the answer of GET /pipelines/:id", ctx do
    pipeline = pipeline(ctx)

    GrpcMock.stub(PipelineMock, :describe, fn _, _ ->
      time = build(Google.Protobuf.Timestamp)

      times =
        for key <- ~w(created_at pending_at queuing_at running_at stopping_at done_at)a,
            do: {key, time}

      fields = [
        project_id: ctx.project.id,
        organization_id: ctx.org.id,
        queue: build(Plumber.Queue, name: "q", type: 1),
        env_vars: [build(Plumber.EnvVariable, name: "A", value: "b")]
      ]

      block = build(Plumber.Block, name: "b", jobs: [build(Plumber.Block.Job, index: 3)])

      build(Plumber.DescribeResponse,
        response_status: build(Plumber.ResponseStatus),
        pipeline: build(Plumber.Pipeline, times ++ fields),
        blocks: [block]
      )
    end)

    assert {200, body} = get("/pipelines/#{pipeline.id}?detailed=true", ctx)

    assert body =~
             ~s("queue":{"type":1,"scope":"","queue_id":"","project_id":"",) <>
               ~s("organization_id":"","name":"q"})

    assert body =~ ~s("env_vars":[{"value":"b","name":"A"}])
    assert body =~ ~s("jobs":[{"status":"","result":"","name":"","job_id":"","index":3}])
    assert body =~ ~s("created_at":"1970-01-01 00:00:00.000000Z")
    refute body =~ "__"
  end

  test "GET /roles", ctx do
    GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
      permissions = ["organization.custom_roles.view", "organization.view"]
      build(RBAC.ListUserPermissionsResponse, permissions: permissions)
    end)

    GrpcMock.stub(RBACMock, :list_roles, fn _, _ ->
      permission = build(RBAC.Permission, id: "p", name: "project.view", scope: 2)
      inherited = build(RBAC.Role, id: "i", scope: 1)
      role = build(RBAC.Role, id: "r", rbac_permissions: [permission], inherited_role: inherited)
      build(RBAC.ListRolesResponse, roles: [role])
    end)

    assert get("/roles", ctx) ==
             {200,
              ~s([{"scope":0,"readonly":false,"rbac_permissions":[{"scope":2,) <>
                ~s("name":"project.view","id":"p","description":""}],"permissions":[],) <>
                ~s("org_id":"","name":"","maps_to":null,"inherited_role":{"scope":1,) <>
                ~s("readonly":false,"rbac_permissions":[],"permissions":[],"org_id":"",) <>
                ~s("name":"","maps_to":null,"inherited_role":null,"id":"i","description":""},) <>
                ~s("id":"r","description":""}])}
  end

  test "GET /self_hosted_agent_types/:name", ctx do
    GrpcMock.stub(SelfHostedMock, :describe, fn _, _ ->
      aws = build(SelfHosted.AgentNameSettings.AWS, account_id: "1", role_name_patterns: "a,b")
      settings = build(SelfHosted.AgentNameSettings, assignment_origin: 2, aws: aws)
      time = build(Google.Protobuf.Timestamp, seconds: 5)

      type =
        build(SelfHosted.AgentType,
          name: "s1-x",
          created_at: time,
          updated_at: time,
          agent_name_settings: settings
        )

      build(SelfHosted.DescribeResponse, agent_type: type)
    end)

    assert get("/self_hosted_agent_types/s1-x", ctx) ==
             {200,
              ~s({"status":{"total_agent_count":0},"spec":{"agent_name_settings":{) <>
                ~s("release_after":0,"aws":{"role_name_patterns":"a,b","account_id":"1"},) <>
                ~s("assignment_origin":"assignment_origin_aws_sts"}},) <>
                ~s("metadata":{"update_time":5,"name":"s1-x","create_time":5}})}
  end

  defp pipeline(ctx) do
    hook = %{id: UUID.uuid4(), project_id: ctx.project.id, branch_id: UUID.uuid4()}
    workflow = Support.Stubs.Workflow.create(hook, ctx.user.id, organization_id: ctx.org.id)
    Support.Stubs.Pipeline.create_initial(workflow)
  end

  defp get(path, ctx) do
    headers = [{"x-semaphore-user-id", ctx.user.id}, {"x-semaphore-org-id", ctx.org.id}]
    {:ok, response} = HTTPoison.get("localhost:4004" <> path, headers)
    {response.status_code, response.body}
  end
end
