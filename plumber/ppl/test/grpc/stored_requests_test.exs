defmodule Ppl.Grpc.StoredRequestsTest do
  @moduledoc """
  What is stored for a request. Later runs, reruns and other versions read it.
  """

  use Ppl.IntegrationCase

  alias InternalApi.Plumber.{PipelineService, ScheduleExtensionRequest, ScheduleRequest}
  alias InternalApi.PlumberWF
  alias Plumber.Proto
  alias Ppl.PplRequests.Model.PplRequestsQueries

  @services [
    GIT_HUB: "git_hub",
    LOCAL: "local",
    SNAPSHOT: "snapshot",
    BITBUCKET: "bitbucket",
    GITLAB: "gitlab",
    GIT: "git"
  ]

  @triggers [HOOK: "hook", SCHEDULE: "schedule", API: "api", MANUAL_RUN: "manual_run"]

  setup do
    Test.Helpers.truncate_db()
    {:ok, channel} = Plumber.Grpc.Connection.connect("localhost:50053")
    {:ok, channel: channel}
  end

  test "a new workflow: every field, service and trigger", %{channel: channel} do
    combinations =
      for({service, _} <- @services, do: {service, :HOOK}) ++
        for {trigger, _} <- @triggers, do: {:GIT_HUB, trigger}

    for {service, trigger} <- combinations do
      request =
        Proto.deep_new!(PlumberWF.ScheduleRequest, %{
          service: service,
          repo: %{
            owner: "owner",
            repo_name: "name",
            branch_name: "ž",
            commit_sha: "1234",
            repository_id: "repository"
          },
          project_id: "project",
          branch_id: "branch",
          hook_id: "hook",
          request_token: UUID.uuid4(),
          snapshot_id: "snapshot",
          definition_file: ".semaphore/semaphore.yml",
          requester_id: "user",
          organization_id: "organization",
          label: "label",
          triggered_by: trigger,
          scheduler_task_id: "task",
          env_vars: [%{name: "A", value: "ž\n\"1\""}, %{name: "B"}],
          git_reference: "refs/heads/ž"
        })

      assert {:ok, %{ppl_id: id, status: %{code: 0, message: ""}}} =
               PlumberWF.WorkflowService.Stub.schedule(channel, request)

      assert stored(id) == %{
               "service" => @services[service],
               "owner" => "owner",
               "repo_name" => "name",
               "branch_name" => "ž",
               "commit_sha" => "1234",
               "repository_id" => "repository",
               "project_id" => "project",
               "branch_id" => "branch",
               "hook_id" => "hook",
               "snapshot_id" => "snapshot",
               "file_name" => "semaphore.yml",
               "working_dir" => ".semaphore",
               "requester_id" => "user",
               "organization_id" => "organization",
               "label" => "label",
               "triggered_by" => @triggers[trigger],
               "scheduler_task_id" => "task",
               "env_vars" => [
                 %{"name" => "A", "value" => "ž\n\"1\""},
                 %{"name" => "B", "value" => ""}
               ],
               "start_in_conceived_state" => false,
               "git_reference" => "refs/heads/ž"
             }
    end
  end

  test "a new workflow with only what is required", %{channel: channel} do
    request =
      Proto.deep_new!(PlumberWF.ScheduleRequest, %{
        repo: %{owner: "owner", repo_name: "name", branch_name: "master", commit_sha: "1234"},
        project_id: "project",
        hook_id: "hook",
        branch_id: "branch",
        request_token: UUID.uuid4(),
        organization_id: "organization",
        requester_id: "user",
        label: "master"
      })

    assert {:ok, %{ppl_id: id}} = PlumberWF.WorkflowService.Stub.schedule(channel, request)
    stored = stored(id)

    assert stored["env_vars"] == []
    assert stored["service"] == "git_hub"
    assert stored["triggered_by"] == "hook"
    assert stored["snapshot_id"] == ""
    assert Enum.all?(Map.keys(stored), &(not String.starts_with?(&1, "__")))
  end

  test "a promotion: variables and secrets", %{channel: channel} do
    request =
      Proto.deep_new!(PlumberWF.ScheduleRequest, %{
        repo: %{owner: "owner", repo_name: "name", branch_name: "master", commit_sha: "1234"},
        project_id: "project",
        hook_id: "hook",
        branch_id: "branch",
        request_token: UUID.uuid4(),
        organization_id: "organization",
        requester_id: "user",
        label: "master"
      })

    assert {:ok, %{ppl_id: id}} = PlumberWF.WorkflowService.Stub.schedule(channel, request)

    promotion =
      Proto.deep_new!(ScheduleExtensionRequest, %{
        ppl_id: id,
        file_path: "/foo/bar/production.yml",
        request_token: UUID.uuid4(),
        env_variables: [%{name: "A", value: "ž\n\"1\""}, %{name: "B"}],
        prev_ppl_artefact_ids: [id],
        promoted_by: "promoter",
        auto_promoted: true,
        secret_names: ["first", "second"]
      })

    assert {:ok, %{ppl_id: promoted_id, response_status: %{code: 0}}} =
             PipelineService.Stub.schedule_extension(channel, promotion)

    expected = %{
      "extension_of" => id,
      "env_vars" => [
        %{"name" => "A", "value" => "ž\n\"1\""},
        %{"name" => "B", "value" => ""}
      ],
      "request_secrets" => [%{"name" => "first"}, %{"name" => "second"}],
      "promoter_id" => "promoter",
      "auto_promoted" => true,
      "file_name" => "production.yml",
      "working_dir" => "/foo/bar",
      "deployment_target_id" => "",
      "service" => "git_hub",
      "triggered_by" => "hook"
    }

    assert expected == promoted_id |> stored() |> Map.take(Map.keys(expected))
  end

  test "a refused request: the reason is in the answer", %{channel: channel} do
    for service <- [:GIT_HUB, :LOCAL, :SNAPSHOT] do
      request =
        Proto.deep_new!(ScheduleRequest, %{
          service: service,
          repo: %{owner: "owner", repo_name: "name", branch_name: "master", commit_sha: "1234"},
          auth: %{client_id: "id"},
          project_id: "project",
          branch_id: "branch",
          hook_id: "hook",
          request_token: UUID.uuid4(),
          definition_file: "a.yml"
        })

      assert {:ok, %{ppl_id: "", response_status: %{code: 1, message: message}}} =
               PipelineService.Stub.schedule(channel, request)

      assert message =~ ~s({:error, :wf_num, %{organization_id: {"can't be blank")
    end
  end

  defp stored(id) do
    assert {:ok, request} = PplRequestsQueries.get_by_id(id)
    request.request_args
  end
end
