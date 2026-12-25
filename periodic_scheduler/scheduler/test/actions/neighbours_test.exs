defmodule Scheduler.Actions.NeighboursTest do
  @moduledoc """
  The kind of a failure in another service decides if a scheduled run is tried again, and what
  is saved about it.
  """

  use ExUnit.Case

  alias InternalApi.PeriodicScheduler.{RunNowRequest, RunNowResponse}
  alias InternalApi.PlumberWF.ScheduleRequest
  alias InternalApi.PlumberWF.ScheduleRequest.{EnvVar, Repo}
  alias Scheduler.Actions.ScheduleWfImpl
  alias Scheduler.Periodics.Model.PeriodicsParam
  alias Scheduler.PeriodicsRepo
  alias Scheduler.PeriodicsTriggers.Model.PeriodicsTriggersQueries
  alias Test.BrokenService

  defmodule RecordingWorkflowService do
    @moduledoc false
    use GRPC.Server, service: InternalApi.PlumberWF.WorkflowService.Service

    def schedule(request, _stream) do
      send(:recorded_requests, {:request, request})

      case Application.get_env(:scheduler, :workflow_answers, []) do
        [code | rest] ->
          Application.put_env(:scheduler, :workflow_answers, rest)
          if is_integer(code), do: raise(GRPC.RPCError, status: code, message: "Größe 100% full")

          %InternalApi.PlumberWF.ScheduleResponse{
            status: %InternalApi.Status{code: code, message: "try again"}
          }

        [] ->
          %InternalApi.PlumberWF.ScheduleResponse{
            status: %InternalApi.Status{code: :OK},
            wf_id: "workflow"
          }
      end
    end
  end

  @grpc_port 50_062
  @mocks [Test.MockProjectService, Test.MockRepositoryService, RecordingWorkflowService]

  @project :projecthub_api_grpc_endpoint
  @repository :repositoryhub_grpc_endpoint
  @workflow :workflow_api_grpc_endpoint

  setup_all do
    GRPC.Server.start(@mocks, @grpc_port)
    on_exit(fn -> GRPC.Server.stop(@mocks) end)
  end

  setup context do
    Test.Support.Factory.truncate_database(context)
    Process.register(self(), :recorded_requests)

    Test.Helpers.put_settings([
      {@project, "localhost:#{@grpc_port}"},
      {@repository, "localhost:#{@grpc_port}"},
      {@workflow, "localhost:#{@grpc_port}"},
      {:mock_project_service_response, "ok"},
      {:mock_repository_service_response, "ok"},
      {:workflow_answers, []},
      # Long enough for each test to stop the run by itself
      {:max_scheduling_duration, 300}
    ])

    {:ok, periodic: periodic} = Test.Support.Factory.setup_periodic(context)

    on_exit(fn ->
      # A run stops when its task is gone
      PeriodicsRepo.query!("TRUNCATE TABLE periodics CASCADE")
      wait_for(fn -> Scheduler.Workers.ScheduleTaskManager.count_children().workers == 0 end)
    end)

    {:ok, periodic: periodic}
  end

  describe "the service with the projects" do
    for {kind, seconds} <- [refuses: 8, closes: 8, silent: 8] do
      @tag kind: kind, seconds: seconds
      test "#{kind}: the run ends", %{periodic: periodic, kind: kind, seconds: seconds} do
        put_address(@project, BrokenService.start(kind))

        assert run(periodic, seconds) ==
                 {"failed", "{:missing_project, #{inspect(periodic.project_id)}}"}

        refute_received {:request, _}
      end
    end

    test "answers with an error: the run ends", %{periodic: periodic} do
      Application.put_env(:scheduler, :mock_project_service_response, "not_found")

      assert run(periodic, 3) == {"failed", "{:missing_project, #{inspect(periodic.project_id)}}"}
    end
  end

  describe "the service with the repositories" do
    @missing_revision ~s({:missing_revision, [commit_sha: "", reference: "refs/heads/master"]})

    for {kind, seconds} <- [refuses: 8, closes: 13, silent: 13] do
      @tag kind: kind, seconds: seconds
      test "#{kind}: the run ends", %{periodic: periodic, kind: kind, seconds: seconds} do
        put_address(@repository, BrokenService.start(kind))

        assert run(periodic, seconds) == {"failed", @missing_revision}
        refute_received {:request, _}
      end
    end

    test "has no such revision: the run ends", %{periodic: periodic} do
      Application.put_env(:scheduler, :mock_repository_service_response, "not_found")

      assert run(periodic, 3) == {"failed", @missing_revision}
    end

    test "is not available for now: the run is tried again", %{periodic: periodic} do
      Application.put_env(:scheduler, :mock_repository_service_response, "unavailable")
      error = ~s({:unavailable, "GitHub API temporarily unavailable"})

      assert run(periodic, 3) == {"running", error}

      Application.put_env(:scheduler, :mock_repository_service_response, "ok")
      assert_receive {:request, _}, 10_000
    end
  end

  describe "the service with the workflows" do
    for {kind, seconds} <- [refuses: 8, closes: 18, silent: 18] do
      @tag kind: kind, seconds: seconds
      test "#{kind}: the run is tried again", %{periodic: periodic, kind: kind, seconds: seconds} do
        put_address(@workflow, BrokenService.start(kind))

        assert {"running", "" <> _} = run(periodic, seconds)

        put_address(@workflow, "localhost:#{@grpc_port}")
        assert_receive {:request, _}, 20_000
        assert wait_for(fn -> match?(%{scheduling_status: "passed"}, trigger(periodic)) end)
        assert %{scheduled_workflow_id: "workflow", error_description: nil} = trigger(periodic)
      end
    end

    test "an error is saved as it was sent", %{periodic: periodic} do
      Application.put_env(:scheduler, :workflow_answers, List.duplicate(14, 50))

      assert {"running", error} = run(periodic, 3)

      assert error =~ "{:grpc_error, %GRPC.RPCError{"
      assert error =~ ~s(message: "Größe 100% full")
      assert error =~ "status: 14"
    end

    # The other service starts one workflow for each token
    test "each try of a run has the same token, and another run has another one", context do
      Application.put_env(:scheduler, :workflow_answers, [
        :RESOURCE_EXHAUSTED,
        14,
        2,
        :INVALID_ARGUMENT
      ])

      tokens = fn ->
        {:ok, _pid} = start(context.periodic)

        for _ <- 1..5 do
          assert_receive {:request, %ScheduleRequest{request_token: token}}, 20_000
          token
        end
      end

      periodic_id = context.periodic.id
      assert [token] = Enum.uniq(tokens.())
      assert %{id: id, attempts: 5, scheduling_status: "passed"} = passed(context.periodic)
      assert token == "#{periodic_id}-#{id}"

      Application.put_env(:scheduler, :workflow_answers, [])
      {:ok, _pid} = start(context.periodic)
      assert_receive {:request, %ScheduleRequest{request_token: other_token}}, 5_000
      assert other_token != token
    end
  end

  test "the whole request for a workflow", context do
    {:ok, periodic: periodic} =
      Test.Support.Factory.setup_periodic(context,
        name: "Second",
        project_id: context.periodic.project_id
      )

    periodic
    |> Ecto.Changeset.change(
      parameters: [
        %PeriodicsParam{name: "SIZE", required: true, default_value: " Größe "},
        %PeriodicsParam{name: "UNSET", required: false}
      ]
    )
    |> PeriodicsRepo.update!()

    {:ok, _pid} = start(periodic)
    assert_receive {:request, request}, 5_000
    %{id: id} = passed(periodic)

    assert ScheduleRequest.encode(request) ==
             ScheduleRequest.encode(%ScheduleRequest{
               service: :GIT_HUB,
               repo: %Repo{branch_name: "master"},
               project_id: periodic.project_id,
               request_token: "#{periodic.id}-#{id}",
               requester_id: periodic.requester_id,
               definition_file: "deploy.yml",
               organization_id: periodic.organization_id,
               label: "master",
               triggered_by: :SCHEDULE,
               scheduler_task_id: periodic.id,
               env_vars: [%EnvVar{name: "SIZE", value: " Größe "}],
               git_reference: "refs/heads/master"
             })
  end

  describe "a manual run" do
    for {key, name, seconds, code, message} <- [
          {@project, "projects", 8, :FAILED_PRECONDITION, "Project lookup"},
          {@repository, "repositories", 13, :FAILED_PRECONDITION,
           "Cannot find git reference refs/heads/master."},
          {@workflow, "workflows", 18, nil, nil}
        ],
        kind <- [:refuses, :closes, :silent] do
      @tag key: key, kind: kind, seconds: seconds, code: code, message: message
      test "the service with the #{name} #{kind}", context do
        put_address(context.key, BrokenService.start(context.kind))

        {time, answer} =
          :timer.tc(fn ->
            Scheduler.Grpc.Server.run_now(
              %RunNowRequest{id: context.periodic.id, requester: UUID.uuid4()},
              nil
            )
          end)

        # As the caller reads it
        answer = answer |> RunNowResponse.encode() |> RunNowResponse.decode()

        assert time < context.seconds * 1_000_000

        if context.code do
          assert answer.status.code == context.code
          assert answer.status.message =~ context.message
          assert answer.trigger == nil
        else
          assert answer.status.code == :INTERNAL
          assert answer.status.message == "Internal error while starting workflow."
          assert %{scheduling_status: "running", attempts: 1} = trigger(context.periodic)
        end
      end
    end
  end

  # Status and error of the run after its first try
  defp run(periodic, seconds) do
    {:ok, _pid} = start(periodic)

    assert wait_for(
             fn -> match?(%{attempts: n} when n > 0, trigger(periodic)) end,
             seconds * 1_000
           )

    # The status of a run that ends is saved right after its error
    Process.sleep(200)
    assert %{scheduled_workflow_id: ""} = trigger = trigger(periodic)
    {trigger.scheduling_status, trigger.error_description}
  end

  defp start(periodic),
    do:
      ScheduleWfImpl.start_schedule_task(
        periodic.id,
        DateTime.add(DateTime.utc_now(), -60, :second)
      )

  defp trigger(periodic) do
    {:ok, triggers} = PeriodicsTriggersQueries.get_n_by_periodic_id(periodic.id, 1)
    List.first(triggers)
  end

  defp passed(periodic) do
    assert wait_for(fn -> match?(%{scheduling_status: "passed"}, trigger(periodic)) end)
    trigger(periodic)
  end

  defp put_address(key, address), do: Application.put_env(:scheduler, key, address)

  defp wait_for(condition, milliseconds \\ 10_000) do
    Enum.any?(1..div(milliseconds, 50), fn _ -> condition.() || (Process.sleep(50) && false) end)
  end
end
