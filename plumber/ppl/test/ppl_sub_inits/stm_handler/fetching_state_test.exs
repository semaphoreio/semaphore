defmodule Ppl.PplSubInits.STMHandler.FetchingState.Test do
  use Ppl.IntegrationCase, async: false

  import Ecto.Query
  import Mock

  alias Ppl.TaskClient
  alias Ppl.PplRequests.Model.PplRequestsQueries
  alias Ppl.PplSubInits.Model.PplSubInitsQueries
  alias Ppl.PplSubInits.STMHandler.FetchingState
  alias InternalApi.Projecthub.DescribeResponse
  alias InternalApi.PreFlightChecksHub, as: PfcApi
  alias Ppl.Actions
  alias Util.Proto

  @url_env_name "INTERNAL_API_URL_PROJECT"
  @url_env_name_pfc "INTERNAL_API_URL_PFC"
  @url_env_name_org "INTERNAL_API_URL_ORGANIZATION"

  setup_all do
    {:ok, %{port: project_port}} = Test.Support.GrpcServerHelper.start_server_with_cleanup(ProjectServiceMock)
    {:ok, %{project_port: project_port}}
  end

  setup %{project_port: project_port} do
    Test.Helpers.truncate_db()
    Test.Support.GrpcServerHelper.setup_service_url(@url_env_name, project_port)

    :ok
  end

  @tag :integration
  test "when pipeline does not need compilation => sub_init goes to regular_init state" do
    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.Ppls.STMHandler.PendingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.RegularInitState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "multiple_valid_whens.yml",
        "label" => "multiple_valid_whens",
        "branch_name" => "multiple_valid_whens"
      }
      |> Test.Helpers.schedule_request_factory(:local)
      |> Actions.schedule()

    :timer.sleep(2_000)

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"

    assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)
    assert exit_func.(:repo, :changes) == {:ok, %{state: "regular_init"}}

    Test.Helpers.stop_all_loopers(loopers)
  end

  @tag :integration
  test "when there is error in fetching org settings => sub_init fails with timeout" do
    System.put_env("INTERNAL_API_URL_ORGANIZATION", "non-existent-url:20034")
    on_exit(fn -> System.put_env("INTERNAL_API_URL_ORGANIZATION", "localhost:50053") end)

    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.Ppls.STMHandler.PendingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.RegularInitState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "multiple_valid_whens.yml",
        "label" => "multiple_valid_whens",
        "branch_name" => "multiple_valid_whens"
      }
      |> Test.Helpers.schedule_request_factory(:local)
      |> Actions.schedule()

    :timer.sleep(2_000)

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"

    assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)
    assert exit_func.(:repo, :changes) == {:error, {:organization_settings, :timeout}}

    Test.Helpers.stop_all_loopers(loopers)
  end

  @tag :integration
  test "when there org settings don't have necessary settings => sub_init goes to done-failed-malformed state" do
    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.Ppls.STMHandler.PendingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.RegularInitState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "one_path.yml",
        "working_dir" => ".semaphore/change_in",
        "label" => "one_path",
        "branch_name" => "one_path"
      }
      |> Test.Helpers.schedule_request_factory(:local)
      |> Actions.schedule()

    {:ok, %{port: org_port}} = Test.Support.GrpcServerHelper.start_server_with_cleanup(OrganizationServiceMock)
    Test.Support.GrpcServerHelper.setup_service_url(@url_env_name_org, org_port)
    on_exit(fn ->
      System.put_env(@url_env_name_org, "localhost:50053")
    end)

    GrpcMock.expect(OrganizationServiceMock, :fetch_organization_settings, fn _request, _stream ->
      Util.Proto.deep_new!(InternalApi.Organization.FetchOrganizationSettingsResponse, %{
        settings: []
      })
    end)

    :timer.sleep(2_000)

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"

    assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

    assert exit_func.(:repo, :changes) ==
             {:ok,
              %{
                state: "done",
                error_description:
                  "Error: \"Machine type and OS image for initialization job are not defined\"",
                result: "failed",
                result_reason: "malformed"
              }}

    GrpcMock.verify!(OrganizationServiceMock)

    Test.Helpers.stop_all_loopers(loopers)
  end

  @tag :integration
  test "when pipeline needs compilation => pipeline goes to compilationa and task is started" do
    ProjectServiceMock
    |> GrpcMock.expect(:describe, fn _req, _ ->
      %{
        metadata: %{status: %{code: :OK}},
        project: %{spec: %{artifact_store_id: "art_id_1"}}
      }
      |> Proto.deep_new!(DescribeResponse)
    end)

    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.Ppls.STMHandler.PendingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.RegularInitState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "one_path.yml",
        "working_dir" => ".semaphore/change_in",
        "label" => "one_path",
        "branch_name" => "one_path"
      }
      |> Test.Helpers.schedule_request_factory(:local)
      |> Actions.schedule()

    :timer.sleep(2_000)

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"

    assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

    assert {:ok, %{state: "compilation", compile_task_id: compl_task_id}} =
             exit_func.(:repo, :changes)

    assert {:ok, ppl_req} = PplRequestsQueries.get_by_id(ppl_id)
    assert ppl_req.request_args["artifact_store_id"] == "art_id_1"

    :timer.sleep(2_000)

    assert {:ok, "done", "passed"} == TaskClient.describe(compl_task_id)

    GrpcMock.verify!(ProjectServiceMock)

    Test.Helpers.stop_all_loopers(loopers)
  end

  @tag :integration
  test "when pipeline has pre-flight checks => pipeline goes to compilationa and task is started" do
    ProjectServiceMock
    |> GrpcMock.expect(:describe, fn _req, _ ->
      %{
        metadata: %{status: %{code: :OK}},
        project: %{spec: %{artifact_store_id: "art_id_1"}}
      }
      |> Proto.deep_new!(DescribeResponse)
    end)

    {:ok, %{port: pfc_port}} = Test.Support.GrpcServerHelper.start_server_with_cleanup(PFCServiceMock)
    Test.Support.GrpcServerHelper.setup_service_url(@url_env_name_pfc, pfc_port)

    on_exit(fn ->
      System.put_env(@url_env_name_pfc, "localhost:50053")
    end)

    PFCServiceMock
    |> GrpcMock.expect(:describe, fn _request, _stream ->
      Proto.deep_new!(PfcApi.DescribeResponse, %{
        status: %{code: :OK},
        pre_flight_checks: %{
          organization_pfc: %{
            commands: [~s[echo "organization PFC"]],
            secrets: ["ORG_SECRET"]
          },
          project_pfc: %{
            commands: [~s[echo "project PFC"]],
            secrets: ["PRJ_SECRET"],
            agent: %{
              machine_type: "e1-standard-4",
              os_image: "ubuntu2004"
            }
          }
        }
      })
    end)

    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.Ppls.STMHandler.PendingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.RegularInitState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "multiple_valid_whens.yml",
        "label" => "multiple_valid_whens",
        "branch_name" => "multiple_valid_whens"
      }
      |> Test.Helpers.schedule_request_factory(:local)
      |> Actions.schedule()

    :timer.sleep(2_000)

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"

    assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

    assert {:ok, %{state: "compilation", compile_task_id: compl_task_id}} =
             exit_func.(:repo, :changes)

    assert {:ok, ppl_req} = PplRequestsQueries.get_by_id(ppl_id)

    assert ppl_req.pre_flight_checks["organization_pfc"] == %{
             "commands" => [~s[echo "organization PFC"]],
             "secrets" => ["ORG_SECRET"]
           }

    assert ppl_req.pre_flight_checks["project_pfc"] == %{
             "commands" => [~s[echo "project PFC"]],
             "secrets" => ["PRJ_SECRET"],
             "agent" => %{
               "machine_type" => "e1-standard-4",
               "os_image" => "ubuntu2004"
             }
           }

    :timer.sleep(4_000)

    assert {:ok, "done", "passed"} == TaskClient.describe(compl_task_id)

    GrpcMock.verify!(ProjectServiceMock)
    GrpcMock.verify!(PFCServiceMock)

    Test.Helpers.stop_all_loopers(loopers)
  end

  @tag :integration
  test "when request parameters set a reserved env var => sub_init fails as malformed before compilation" do
    {:ok, %{port: pfc_port}} = Test.Support.GrpcServerHelper.start_server_with_cleanup(PFCServiceMock)
    Test.Support.GrpcServerHelper.setup_service_url(@url_env_name_pfc, pfc_port)

    on_exit(fn ->
      System.put_env(@url_env_name_pfc, "localhost:50053")
    end)

    PFCServiceMock
    |> GrpcMock.expect(:describe, 0, fn _request, _stream -> raise "pre-flight checks were fetched" end)

    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "multiple_valid_whens.yml",
        "label" => "multiple_valid_whens",
        "branch_name" => "multiple_valid_whens"
      }
      |> Test.Helpers.schedule_request_factory(:local)
      |> Actions.schedule()

    :timer.sleep(2_000)

    {:ok, ppl_req} = PplRequestsQueries.get_by_id(ppl_id)

    request_args =
      Map.put(ppl_req.request_args, "env_vars", [
        %{"name" => "SEMAPHORE_PIPELINE_RESULT", "value" => "passed"}
      ])

    Ppl.EctoRepo.update_all(
      from(pr in Ppl.PplRequests.Model.PplRequests, where: pr.id == ^ppl_id),
      set: [request_args: request_args]
    )

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"

    assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

    assert exit_func.(:repo, :changes) ==
             {:ok,
              %{
                state: "done",
                result: "failed",
                result_reason: "malformed",
                error_description:
                  ~s(Error: "Reserved environment variables cannot be set: SEMAPHORE_PIPELINE_RESULT \(parameters\)")
              }}

    GrpcMock.verify!(PFCServiceMock)

    Test.Helpers.stop_all_loopers(loopers)
  end

  @tag :integration
  test "when pipeline comes from git service => sub_init goes to compilation and task is started" do
    ProjectServiceMock
    |> GrpcMock.expect(:describe, fn _req, _ ->
      %{
        metadata: %{status: %{code: :OK}},
        project: %{spec: %{artifact_store_id: "art_id_1"}}
      }
      |> Proto.deep_new!(DescribeResponse)
    end)

    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.Ppls.STMHandler.PendingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.RegularInitState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "multiple_valid_whens.yml",
        "label" => "multiple_valid_whens",
        "branch_name" => "multiple_valid_whens"
      }
      |> Test.Helpers.schedule_request_factory(:git)
      |> Actions.schedule()

    :timer.sleep(2_000)

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"

    assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)
    assert {:ok, %{state: "compilation", compile_task_id: compl_task_id}} =
             exit_func.(:repo, :changes)

    :timer.sleep(2_000)

    assert {:ok, "done", "passed"} == TaskClient.describe(compl_task_id)

    GrpcMock.verify!(ProjectServiceMock)

    Test.Helpers.stop_all_loopers(loopers)
  end

  describe "when fetching the YAML file fails" do
    @token_error "Semaphore could not get a Bitbucket access token for the project owner."

    @tag :integration
    test "a retryable error is retried while attempts are left" do
      psi = fetching_psi()

      with_mock Block.CodeRepo, [:passthrough], get_file: fn _args, _wf_id -> {:error, @token_error} end do
        assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)
        assert exit_func.(:repo, :changes) == {:error, {:fetch_failed, @token_error}}
      end
    end

    @tag :integration
    test "a retryable error on the last attempt fails the pipeline and says why" do
      psi = fetching_psi() |> Map.put(:recovery_count, beholder_threshold())

      with_mock Block.CodeRepo, [:passthrough], get_file: fn _args, _wf_id -> {:error, @token_error} end do
        assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

        assert {:ok, %{state: "done", result: "failed", result_reason: "stuck", error_description: desc}} =
                 exit_func.(:repo, :changes)

        assert desc == "Error: could not fetch the pipeline file from the repository: " <> @token_error
      end
    end

    @tag :integration
    test "a non-string error on the last attempt is logged, not shown" do
      psi = fetching_psi() |> Map.put(:recovery_count, beholder_threshold())

      crash =
        {:shutdown,
         {%MatchError{term: {:error, :econnrefused}},
          [
            {Block.RepoHubClient, :get_file_, 3,
             [file: ~c"lib/block/repo_hub_client.ex", line: 35]}
          ]}}

      with_mock Block.CodeRepo, [:passthrough], get_file: fn _args, _wf_id -> {:error, crash} end do
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

            assert {:ok, %{result_reason: "stuck", error_description: desc}} =
                     exit_func.(:repo, :changes)

            assert desc ==
                     "Error: could not fetch the pipeline file from the repository: " <>
                       "An internal error occurred while fetching the pipeline file, please try again."

            refute desc =~ "RepoHubClient"
            refute desc =~ "repo_hub_client.ex"
            refute desc =~ "econnrefused"
          end)

        assert log =~ "Last attempt to fetch the pipeline file failed"
        assert log =~ "Block.RepoHubClient"
        assert log =~ "econnrefused"
      end
    end

    @tag :integration
    test "a timeout on the last attempt is logged, not shown" do
      psi = fetching_psi() |> Map.put(:recovery_count, beholder_threshold())

      with_mock Block.CodeRepo, [:passthrough],
        get_file: fn _args, _wf_id -> {:error, {:timeout, 3_000}} end do
        log =
          ExUnit.CaptureLog.capture_log(fn ->
            assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

            assert {:ok, %{result_reason: "stuck", error_description: desc}} =
                     exit_func.(:repo, :changes)

            assert desc =~ "An internal error occurred while fetching the pipeline file"
            refute desc =~ "timeout"
          end)

        assert log =~ "{:timeout, 3000}"
      end
    end

    @tag :integration
    test "a malformed (not found) answer still fails on the first attempt" do
      psi = fetching_psi()
      not_found = {"File '.semaphore/semaphore.yml' is not available", "owner must reconnect"}

      with_mock Block.CodeRepo, [:passthrough], get_file: fn _args, _wf_id -> {:error, {:malformed, not_found}} end do
        assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)

        assert {:ok, %{state: "done", result: "failed", result_reason: "malformed", error_description: desc}} =
                 exit_func.(:repo, :changes)

        assert desc =~ "owner must reconnect"
      end
    end

    @tag :integration
    test "a successful fetch on the last attempt proceeds normally" do
      psi = fetching_psi() |> Map.put(:recovery_count, beholder_threshold())

      assert {:ok, exit_func} = FetchingState.scheduling_handler(psi)
      assert exit_func.(:repo, :changes) == {:ok, %{state: "regular_init"}}
    end
  end

  defp beholder_threshold, do: Application.get_env(:ppl, :beholder_sub_init_threshold_count)

  defp fetching_psi do
    loopers =
      []
      |> Enum.concat([Task.Supervisor.start_link(name: PplsTaskSupervisor)])
      |> Enum.concat([Ppl.Ppls.STMHandler.InitializingState.start_link()])
      |> Enum.concat([Ppl.Ppls.STMHandler.PendingState.start_link()])
      |> Enum.concat([Ppl.PplSubInits.STMHandler.CreatedState.start_link()])

    {:ok, %{ppl_id: ppl_id}} =
      %{
        "repo_name" => "22_skip_block",
        "file_name" => "multiple_valid_whens.yml",
        "label" => "multiple_valid_whens",
        "branch_name" => "multiple_valid_whens"
      }
      |> Test.Helpers.schedule_request_factory(:local)
      |> Actions.schedule()

    :timer.sleep(2_000)
    Test.Helpers.stop_all_loopers(loopers)

    assert {:ok, psi} = PplSubInitsQueries.get_by_id(ppl_id)
    assert psi.state == "fetching"
    psi
  end
end
