defmodule PipelinesAPI.EnumValuesTest do
  @moduledoc """
  Pins what the API makes of every enum value that a service answers with. The services are
  asked over gRPC, because the protobuf library decides what a decoded value looks like.
  """

  use ExUnit.Case

  import Support.Messages, only: [build: 1, build: 2]

  alias InternalApi.{Loghub, Plumber, PlumberWF, RBAC, SelfHosted, User}
  alias InternalApi.ServerFarm.Job, as: ServerFarm

  setup do
    Support.Stubs.reset()
    on_exit(fn -> Support.Stubs.reset() end)

    conn =
      Plug.Test.conn(:get, "/")
      |> Plug.Conn.put_req_header("x-semaphore-org-id", "org")
      |> Plug.Conn.put_req_header("x-semaphore-user-id", "user")

    {:ok, conn: conn}
  end

  describe "a pipeline and its blocks" do
    test "state" do
      states = ~w(initializing pending queuing running stopping done)
      assert Enum.map(0..5, &pipeline(state: &1).state) == states

      states = ~w(waiting running stopping done initializing)
      assert Enum.map(0..4, &block(state: &1).state) == states
    end

    test "result" do
      results = ~w(passed stopped canceled failed)
      assert Enum.map(0..3, &pipeline(state: 5, result: &1).result) == results
      assert Enum.map(0..3, &block(state: 3, result: &1).result) == results
    end

    test "reason of the result" do
      reasons = ~w(test malformed stuck user internal strategy fast_failing deleted timeout)

      assert Enum.map(0..8, &pipeline(state: 5, result_reason: &1).result_reason) == reasons

      assert Enum.map(0..9, &block(state: 3, result_reason: &1).result_reason) ==
               reasons ++ ["skipped"]
    end

    test "a value that this version doesn't know fails the request" do
      for fields <- [[state: 99], [state: 5, result: 99], [state: 5, result_reason: 99]] do
        assert catch_error(describe_pipeline(fields, []))
      end

      assert catch_error(describe_pipeline([], state: 99))
    end

    test "in a list" do
      ppl = &build(Plumber.Pipeline, state: &1, result: &2, result_reason: &3)

      list = fn pipelines ->
        GrpcMock.stub(PipelineMock, :list, fn _, _ ->
          build(Plumber.ListResponse,
            response_status: build(Plumber.ResponseStatus),
            pipelines: pipelines,
            page_number: 1,
            page_size: 30
          )
        end)

        PipelinesAPI.PipelinesClient.list(%{"project_id" => "p"})
      end

      assert {:ok, %{entries: [done, running]}} = list.([ppl.(5, 3, 8), ppl.(3, 0, 0)])
      assert {done.state, done.result, done.result_reason} == {:DONE, :FAILED, :TIMEOUT}
      assert running.state == :RUNNING
      refute Map.has_key?(running, :result) or Map.has_key?(running, :result_reason)
    end
  end

  test "what triggered a workflow" do
    describe = fn triggered_by, full? ->
      GrpcMock.stub(WorkflowMock, :describe, fn _, _ ->
        workflow =
          build(PlumberWF.WorkflowDetails,
            triggered_by: triggered_by,
            created_at: build(Google.Protobuf.Timestamp)
          )

        build(PlumberWF.DescribeResponse,
          status: build(InternalApi.Status),
          workflow: workflow
        )
      end)

      with {:ok, %{workflow: workflow}} <- PipelinesAPI.WorkflowClient.describe("w", full?),
           do: workflow.triggered_by
    end

    assert Enum.map(0..3, &describe.(&1, true)) == ~w(hook schedule api manual_run)
    assert Enum.map(0..3, &describe.(&1, false)) == [:HOOK, :SCHEDULE, :API, :MANUAL_RUN]
    assert {:error, _} = describe.(99, true)
    assert {:error, _} = describe.(99, false)
  end

  test "state and result of a job" do
    describe = fn fields ->
      GrpcMock.stub(JobMock, :describe, fn _, _ ->
        build(ServerFarm.DescribeResponse,
          status: build(InternalApi.ResponseStatus),
          job: build(ServerFarm.Job, fields)
        )
      end)

      PipelinesAPI.JobsClient.describe(%{"job_id" => "j"})
    end

    states = ~w(pending enqueued scheduled started finished dispatched)

    for {state, number} <- Enum.with_index(states) do
      assert {:ok, %{state: ^state}} = describe.(state: number)
    end

    for {result, number} <- Enum.with_index(~w(passed failed stopped)) do
      assert {:ok, %{result: ^result}} = describe.(result: number)
    end

    assert {:error, _} = describe.(state: 99)
    assert {:error, _} = describe.(result: 99)
  end

  describe "roles and members" do
    test "scope of a role" do
      describe = fn scope ->
        GrpcMock.stub(RBACMock, :describe_role, fn _, _ ->
          build(RBAC.DescribeRoleResponse, role: build(RBAC.Role, scope: scope))
        end)

        {:ok, role} = PipelinesAPI.RBACClient.describe_role(%{role_id: "r", org_id: "o"})
        role.scope
      end

      assert Enum.map([0, 1, 2, 99], describe) == ~w(unspecified org project unknown)
    end

    test "only roles with the scope of a project can be given in a project" do
      GrpcMock.stub(RBACMock, :list_roles, fn _, _ ->
        roles = Enum.map([0, 1, 2, 99], &build(RBAC.Role, id: "scope #{&1}", scope: &1))
        build(RBAC.ListRolesResponse, roles: roles)
      end)

      assert {:ok, [role]} = PipelinesAPI.RBACClient.list_project_scope_roles(%{org_id: "o"})
      assert {role.id, role.scope} == {"scope 2", 2}
    end

    test "kind of a member and source of a role" do
      members = fn subject_type, source ->
        GrpcMock.stub(RBACMock, :list_members, fn _, _ ->
          binding = build(RBAC.SubjectRoleBinding, role: build(RBAC.Role), source: source)

          member =
            build(RBAC.ListMembersResponse.Member,
              subject: build(RBAC.Subject, subject_type: subject_type),
              subject_role_bindings: [binding]
            )

          build(RBAC.ListMembersResponse, members: [member], total_pages: 1)
        end)

        {:ok, %{members: [member]}} = PipelinesAPI.RBACClient.list_org_members(%{org_id: "o"})
        {member.subject_type, hd(member.roles).source}
      end

      assert Enum.map([0, 1, 2, 99], &elem(members.(&1, 0), 0)) ==
               ~w(user group service_account unknown)

      assert Enum.map(Enum.concat(0..7, [99]), &elem(members.(0, &1), 1)) ==
               ~w(unspecified manually github bitbucket gitlab scim inherited_from_org_role) ++
                 ~w(saml_jit unknown)
    end

    test "the provider of an invited person is not named", %{conn: conn} do
      for provider <- 0..2 do
        GrpcMock.stub(GuardMock, :invite_collaborators, fn _, _ ->
          invitee =
            build(InternalApi.Guard.Invitee,
              email: "a@example.com",
              provider: build(User.RepositoryProvider, type: provider, login: "a")
            )

          build(InternalApi.Guard.InviteCollaboratorsResponse, invitees: [invitee])
        end)

        params = %{"email" => "a@example.com", "provider" => "gitlab", "handle" => "a"}
        assert {:ok, invitee} = PipelinesAPI.GuardClient.invite_collaborators(params, conn)
        assert {invitee.email, invitee.handle, invitee.provider} == {"a@example.com", "a", ""}
      end
    end
  end

  test "a self-hosted agent and its type", %{conn: conn} do
    agent = fn state ->
      GrpcMock.stub(SelfHostedMock, :describe_agent, fn _, _ ->
        time = build(Google.Protobuf.Timestamp)
        agent = build(SelfHosted.Agent, state: state, connected_at: time, disabled_at: time)
        build(SelfHosted.DescribeAgentResponse, agent: agent)
      end)

      params = %{"agent_name" => "a"}

      with {:ok, agent} <- PipelinesAPI.SelfHostedHubClient.describe_agent(params, conn),
           do: agent.status.state
    end

    assert Enum.map([0, 1], agent) == ~w(waiting_for_job running_job)
    assert {:error, _} = agent.(99)

    origin = fn origin ->
      GrpcMock.stub(SelfHostedMock, :describe, fn _, _ ->
        time = build(Google.Protobuf.Timestamp)
        settings = build(SelfHosted.AgentNameSettings, assignment_origin: origin)

        type =
          build(SelfHosted.AgentType,
            created_at: time,
            updated_at: time,
            agent_name_settings: settings
          )

        build(SelfHosted.DescribeResponse, agent_type: type)
      end)

      params = %{"agent_type_name" => "a"}

      with {:ok, type} <- PipelinesAPI.SelfHostedHubClient.describe(params, conn),
           do: type.spec.agent_name_settings.assignment_origin
    end

    assert Enum.map([0, 1, 2], origin) ==
             ~w(assignment_origin_unspecified assignment_origin_agent assignment_origin_aws_sts)

    assert {:error, _} = origin.(99)
  end

  test "status of an answer of the log service" do
    logs = fn code ->
      GrpcMock.stub(LoghubMock, :get_log_events, fn _, _ ->
        status = build(InternalApi.ResponseStatus, code: code, message: "text")
        build(Loghub.GetLogEventsResponse, status: status, events: ["{}"])
      end)

      PipelinesAPI.LoghubClient.get_log_events("j")
    end

    assert logs.(0) == {:ok, ["{}"]}
    assert logs.(1) == {:error, {:not_found, "text"}}
    assert logs.(99) == {:error, {:internal, "Internal error"}}
  end

  defp pipeline(fields) do
    {:ok, %{pipeline: pipeline}} = describe_pipeline(fields, [])
    pipeline
  end

  defp block(fields) do
    {:ok, %{blocks: [block]}} = describe_pipeline([], fields)
    block
  end

  defp describe_pipeline(pipeline_fields, block_fields) do
    GrpcMock.stub(PipelineMock, :describe, fn _, _ ->
      time = build(Google.Protobuf.Timestamp)

      times =
        for key <- ~w(created_at pending_at queuing_at running_at stopping_at done_at)a,
            do: {key, time}

      build(Plumber.DescribeResponse,
        response_status: build(Plumber.ResponseStatus),
        pipeline: build(Plumber.Pipeline, times ++ pipeline_fields),
        blocks: [build(Plumber.Block, block_fields)]
      )
    end)

    PipelinesAPI.PipelinesClient.describe("p", %{"detailed" => "true"})
  end
end
