defmodule Front.WireValuesTest do
  @moduledoc """
  Pins what becomes of the values that other services send, and which values are never sent.
  The services are asked over gRPC, because the protobuf library decides both.
  """

  use FrontWeb.ConnCase

  alias Front.Models.{Job, Pipeline, Project, RepoProxy}
  alias InternalApi.{Plumber, Projecthub, ServerFarm}
  alias Support.Stubs.DB

  @moduletag capture_log: true

  setup %{conn: conn} do
    Support.Stubs.build_shared_factories()
    org = DB.first(:organizations)
    user = DB.first(:users)
    Support.Stubs.PermissionPatrol.allow_everything(org.id, user.id)

    conn =
      conn
      |> put_req_header("x-semaphore-org-id", org.id)
      |> put_req_header("x-semaphore-user-id", user.id)

    {:ok, conn: conn, org: org, user: user, project: DB.first(:projects)}
  end

  describe "enum values" do
    test "of a pipeline" do
      states = ~w(INITIALIZING PENDING QUEUING RUNNING STOPPING DONE)a
      results = ~w(PASSED STOPPED CANCELED FAILED)a
      reasons = ~w(TEST MALFORMED STUCK USER INTERNAL STRATEGY FAST_FAILING DELETED TIMEOUT)a

      assert Enum.map(0..5, &pipeline(state: &1).state) == states
      assert Enum.map(0..3, &pipeline(result: &1).result) == results
      assert Enum.map(0..8, &pipeline(result_reason: &1).result_reason) == reasons
    end

    test "of a block" do
      states = ~w(WAITING RUNNING STOPPING DONE INITIALIZING)a
      results = ~w(PASSED STOPPED CANCELED FAILED)a

      reasons =
        ~w(TEST MALFORMED STUCK USER INTERNAL STRATEGY FAST_FAILING DELETED TIMEOUT SKIPPED)a

      assert Enum.map(0..4, &block(state: &1).state) == states
      assert Enum.map(0..3, &block(result: &1).result) == results
      assert Enum.map(0..9, &block(result_reason: &1).result_reason) == reasons

      assert block(state: 3, result_reason: 9).skipped?
      refute block(state: 3, result_reason: 0).skipped?
    end

    test "of a job" do
      assert Enum.map(0..3, &job(state: &1).state) == ~w(pending pending pending running)

      assert Enum.map(0..2, &job(state: 4, result: &1).state) == ~w(passed failed stopped)
    end

    test "of a project", %{org: org} do
      assert Enum.map(0..4, &project(org, [run_on: [&1]], [])) ==
               [
                 {[:build_branches], false},
                 {[:build_tags], false},
                 {[:build_prs], false},
                 {[:build_forked_prs], false},
                 {[:build_draft_prs], false}
               ]

      assert {_, false} = project(org, [], visibility: 0)
      assert {_, true} = project(org, [], visibility: 1)
    end

    test "that this version doesn't know end the request" do
      for fields <- [[state: 99], [result: 99], [result_reason: 99]] do
        assert catch_error(pipeline(fields))
        assert catch_error(block(fields))
      end
    end
  end

  describe "a value that doesn't fit its field" do
    test "isn't sent", %{project: project} do
      test = self()

      FunRegistry.set!(Support.FakeServices.RepoProxyService, :list_blocked_hooks, fn _, _ ->
        send(test, :called)
        %InternalApi.RepoProxy.ListBlockedHooksResponse{status: %InternalApi.ResponseStatus{}}
      end)

      for value <- [nil, 5, true, ["a"], %{}] do
        assert_raise Protobuf.InvalidError, fn -> RepoProxy.list_blocked(project.id, value) end
        assert_raise Protobuf.InvalidError, fn -> RepoProxy.list_blocked(value, "") end
      end

      refute_received :called
      assert RepoProxy.list_blocked(project.id, "") == []
      assert_received :called
    end

    test "loses its upper bits if it is a number", %{org: org, user: user} do
      test = self()

      GrpcMock.stub(ProjecthubMock, :list, fn request, _ ->
        send(test, request.pagination.page)

        %Projecthub.ListResponse{
          metadata: %Projecthub.ResponseMeta{status: %Projecthub.ResponseMeta.Status{}},
          pagination: %Projecthub.PaginationResponse{}
        }
      end)

      assert Project.list_(org.id, user.id, 99_999_999_999_999_999_999)
      assert_received 1_661_992_959
    end
  end

  describe "text that isn't valid UTF-8" do
    @log_id "3f1c2d4e-5a6b-4c7d-8e9f-0a1b2c3d4e5f"

    test "in a log is passed on in the plain log and fails the other one" do
      assert JobPage.Events.raw_logs(@log_id, 0, 1000) =~ <<"caf", 0xE9, " ok">>
      assert catch_error(JobPage.Events.fetch_events(@log_id, 0))
    end

    test "in a commit message is shown on the page", %{conn: conn} do
      hook = DB.first(:hooks)
      DB.update(:hooks, put_in(hook.api_model.commit_message, <<"caf", 0xE9, " fix">>))

      conn = get(conn, "/workflows/#{DB.first(:workflows).id}")

      assert conn.status == 200
      assert conn.resp_body =~ <<"caf", 0xE9, " fix">>
    end
  end

  defp pipeline(fields, blocks \\ []) do
    id = Ecto.UUID.generate()

    pipeline = struct(DB.first(:pipelines).api_model, [ppl_id: id] ++ fields)

    GrpcMock.stub(PipelineMock, :describe, fn _, _ ->
      %Plumber.DescribeResponse{
        response_status: %Plumber.ResponseStatus{},
        pipeline: pipeline,
        blocks: blocks
      }
    end)

    Pipeline.find(id)
  end

  defp block(fields) do
    [block] = pipeline([], [struct(%Plumber.Block{block_id: "1"}, fields)]).blocks
    block
  end

  defp job(fields) do
    GrpcMock.stub(InternalJobMock, :describe, fn request, _ ->
      %ServerFarm.Job.DescribeResponse{
        status: %InternalApi.ResponseStatus{code: 0},
        job:
          struct(
            %ServerFarm.Job.Job{
              id: request.job_id,
              timeline: %ServerFarm.Job.Job.Timeline{}
            },
            fields
          )
      }
    end)

    Job.find(Ecto.UUID.generate())
  end

  # Which builds are on, and whether the project is public
  defp project(org, repository, spec) do
    model = DB.first(:projects).api_model
    model = update_in(model.spec, &struct(&1, spec))
    model = update_in(model.spec.repository, &struct(&1, repository))

    GrpcMock.stub(ProjecthubMock, :describe, fn _, _ ->
      %Projecthub.DescribeResponse{
        metadata: %Projecthub.ResponseMeta{status: %Projecthub.ResponseMeta.Status{}},
        project: model
      }
    end)

    project = Project.find(model.metadata.name, org.id)

    builds =
      for build <- ~w(build_tags build_branches build_prs build_forked_prs build_draft_prs)a,
          Map.fetch!(project, build),
          do: build

    {builds, project.public}
  end
end
