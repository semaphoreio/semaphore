defmodule Block.AnswersOfServicesTest do
  @moduledoc """
  What the clients make of encoded answers, for every value of the enums that they read,
  and the requests that they send.
  """

  use ExUnit.Case, async: false

  alias Block.TaskApiClient.GrpcClient
  alias InternalApi.{Paparazzo, Repository, Task}
  alias Plumber.Proto
  alias Test.Support.GrpcServerHelper

  @created %{seconds: 1_700_000_000, nanos: 123_456_789}
  @created_as_time ~U[2023-11-14 22:13:20.123456Z]

  defmodule Tasks do
    use GRPC.Server, service: InternalApi.Task.TaskService.Service, codecs: [Plumber.Grpc.Messages]

    def schedule(request, _stream), do: answer(request)
    def describe(request, _stream), do: answer(request)
    def terminate(request, _stream), do: answer(request)

    defp answer(request) do
      send(:answers_test, {:request, request.__struct__.encode(request)})
      Application.get_env(:block, :test_answer)
    end
  end

  defmodule Repositories do
    use GRPC.Server, service: InternalApi.Repository.RepositoryService.Service, codecs: [Plumber.Grpc.Messages]

    def get_file(request, _stream), do: answer(request)
    def describe_many(request, _stream), do: answer(request)
    def get_changed_file_paths(request, _stream), do: answer(request)

    defp answer(request) do
      send(:answers_test, {:request, request.__struct__.encode(request)})

      case Application.get_env(:block, :test_answer) do
        {:raise, status} -> raise GRPC.RPCError, status: status, message: "text"
        message -> message
      end
    end
  end

  defmodule Snapshots do
    use GRPC.Server, service: InternalApi.Paparazzo.SnapshotService.Service, codecs: [Plumber.Grpc.Messages]
    def get_file(_request, _stream), do: Application.get_env(:block, :test_answer)
  end

  setup do
    Process.register(self(), :answers_test)
    :ok
  end

  describe "tasks" do
    setup do: {:ok, url: start(Tasks)}

    test "each state and result", %{url: url} do
      for state <- [:RUNNING, :STOPPING, :FINISHED], result <- [:PASSED, :FAILED, :STOPPED] do
        answer(Task.DescribeResponse, task: %{id: "task", state: state, result: result})

        assert {:ok, %{task: task}} = GrpcClient.describe("task", url)
        assert %{state: ^state, result: ^result, jobs: []} = task
        assert %{created_at: nil, finished_at: nil} = task
      end

      assert_requested(Task.DescribeRequest, %{task_id: "task"})
    end

    test "each state and result of a job", %{url: url} do
      for state <- [:ENQUEUED, :RUNNING, :STOPPING, :FINISHED],
          result <- [:PASSED, :FAILED, :STOPPED] do
        job = %{id: "job", index: 3, name: "ž", state: state, result: result, priority: 95}
        jobs = [Map.put(job, :created_at, @created), %{id: "other"}]
        answer(Task.DescribeResponse, task: %{id: "task", jobs: jobs})

        assert {:ok, %{task: %{jobs: [first, other]}}} = GrpcClient.describe("task", url)
        assert ^job = Map.take(first, Map.keys(job))
        assert %{created_at: @created_as_time, started_at: nil, original_job_id: ""} = first
        assert %{id: "other", index: 0, state: :ENQUEUED, result: :PASSED} = other
      end
    end

    test "an empty time", %{url: url} do
      task = %{id: "task", created_at: %{seconds: 0, nanos: 0}, finished_at: @created}
      answer(Task.DescribeResponse, task: task)

      assert {:ok, %{task: %{created_at: :invalid_datetime, finished_at: @created_as_time}}} =
               GrpcClient.describe("task", url)
    end

    test "no task in the answer", %{url: url} do
      answer(Task.DescribeResponse, %{})
      assert {:ok, %{task: nil}} = GrpcClient.describe("task", url)
    end

    test "a stop", %{url: url} do
      answer(Task.TerminateResponse, message: "text")
      assert {:ok, %{message: "text"}} = GrpcClient.terminate("task", url)
      assert_requested(Task.TerminateRequest, %{task_id: "task"})
    end

    test "all fields of a new task, with each strategy for failures", %{url: url} do
      for {fail_fast, name} <- [
            {nil, :NONE},
            {"none", :NONE},
            {"stop", :STOP},
            {"cancel", :CANCEL}
          ] do
        answer(Task.ScheduleResponse, task: %{id: "task", state: :RUNNING})

        assert {:ok, %{id: "task", state: :RUNNING}} =
                 fail_fast |> definition() |> GrpcClient.schedule(params(), url)

        assert_requested(Task.ScheduleRequest, Map.put(expected_request(), :fail_fast, name))
      end
    end
  end

  describe "repositories" do
    setup do: start(Repositories, "INTERNAL_API_URL_REPOSITORY")

    test "a file" do
      answer(Repository.GetFileResponse, file: %{path: "p", content: Base.encode64("ž\n\0")})
      assert {:ok, "ž\n\0"} = Block.RepoHubClient.get_file("repository", "1234", "path")

      assert_requested(Repository.GetFileRequest, %{
        repository_id: "repository",
        commit_sha: "1234",
        path: "path"
      })

      answer(Repository.GetFileResponse, file: %{content: "ž"})

      assert {:error, {:malformed, "Invalid content encoding."}} =
               Block.RepoHubClient.get_file("repository", "1234", "path")
    end

    test "each status of a refused call" do
      for status <- 1..16 do
        Application.put_env(:block, :test_answer, {:raise, status})
        expected = if status == 5, do: {:malformed, "text"}, else: "text"

        assert {status, {:error, expected}} ==
                 {status, Block.RepoHubClient.get_file("repository", "1234", "path")}

        assert {status, {:error, "text"}} == {status, Block.RepoHubClient.get_repo_id("project")}
        assert {status, {:error, "text"}} == {status, Block.RepoHubClient.get_changes(%{})}
      end
    end

    test "the repository of a project" do
      answer(Repository.DescribeManyResponse, repositories: [%{id: "first"}, %{id: "second"}])
      assert {:ok, "first"} = Block.RepoHubClient.get_repo_id("project")
      assert_requested(Repository.DescribeManyRequest, %{project_ids: ["project"]})

      answer(Repository.DescribeManyResponse, %{})
      assert {:error, "There are no repositories" <> _} = Block.RepoHubClient.get_repo_id("p")
    end

    test "changed files, for each way to compare" do
      answer(Repository.GetChangedFilePathsResponse, changed_file_paths: ["a", "ž"])

      for type <- [:HEAD_TO_MERGE_BASE, :HEAD_TO_HEAD] do
        params = %{
          head_rev: %{commit_sha: "1", reference: "refs/heads/a"},
          base_rev: %{commit_sha: "2", reference: ""},
          repository_id: "repository",
          comparison_type: type
        }

        assert {:ok, ["a", "ž"]} = Block.RepoHubClient.get_changes(params)
        assert_requested(Repository.GetChangedFilePathsRequest, params)
      end
    end
  end

  test "snapshots: each code" do
    start(Snapshots, "PAPARAZZO_URL")

    for code <- 0..16 do
      status = %{code: code, message: "text"}
      answer(Paparazzo.GetFileResponse, status: status, content: "content")

      case {code, Block.CodeRepo.Snapshot.get_file("id", "path")} do
        {0, result} -> assert result == {:ok, "content"}
        {5, result} -> assert {:error, {:malformed, "snapshot_id: 'id', pathfile" <> _}} = result
        {_, result} -> assert {:error, %{status: %{code: ^code, message: "text"}}} = result
      end
    end
  end

  defp definition(fail_fast) do
    %{
      "agent" => %{
        "machine" => %{"type" => "e1-standard-2", "os_image" => "ubuntu2404"},
        "containers" => [
          %{
            "name" => "main",
            "image" => "ruby:3",
            "command" => "sleep 1",
            "user" => "root",
            "entrypoint" => "sh",
            "env_vars" => [%{"name" => "C", "value" => "c"}],
            "secrets" => [%{"name" => "container"}]
          }
        ],
        "image_pull_secrets" => [%{"name" => "pull"}]
      },
      "prologue" => %{"commands" => ["checkout"]},
      "epilogue" => %{
        "always" => %{"commands" => ["always"]},
        "on_pass" => %{"commands" => ["pass"]},
        "on_fail" => %{"commands" => ["fail"]}
      },
      "secrets" => [%{"name" => "secret"}],
      "ppl_env_variables" => [%{"name" => "P", "value" => "1"}],
      "env_vars" => [%{"name" => "B", "value" => "2"}],
      "jobs" => [
        %{
          "name" => "First",
          "commands" => ["echo ž", "make \\\n test"],
          "env_vars" => [%{"name" => "J", "value" => ""}],
          "execution_time_limit" => %{"hours" => 2, "minutes" => 5},
          "priority" => [
            %{"value" => 90, "when" => "branch =~ '^rel'"},
            %{"value" => 70, "when" => "branch = 'master'"},
            %{"value" => 10, "when" => true}
          ]
        },
        %{"name" => "Second", "commands" => []}
      ]
    }
    |> Map.merge(if fail_fast, do: %{"fail_fast" => fail_fast}, else: %{})
  end

  defp params do
    %{
      "request_token" => "token",
      "ppl_id" => "pipeline",
      "wf_id" => "workflow",
      "hook_id" => "hook",
      "project_id" => "project",
      "repository_id" => "repository",
      "deployment_target_id" => "target",
      "org_id" => "organization",
      "ppl_args" => %{"git_ref_type" => "branch", "label" => "master", "ppl_priority" => 60}
    }
  end

  defp expected_request do
    job = %{
      agent: %{
        machine: %{type: "e1-standard-2", os_image: "ubuntu2404"},
        containers: [
          %{
            name: "main",
            image: "ruby:3",
            command: "sleep 1",
            user: "root",
            entrypoint: "sh",
            env_vars: [%{name: "C", value: "c"}],
            secrets: [%{name: "container"}]
          }
        ],
        image_pull_secrets: [%{name: "pull"}]
      },
      secrets: [%{name: "secret"}],
      prologue_commands: ["checkout"],
      epilogue_always_cmds: ["always"],
      epilogue_on_pass_cmds: ["pass"],
      epilogue_on_fail_cmds: ["fail"]
    }

    variables = [%{name: "P", value: "1"}, %{name: "B", value: "2"}]

    first = %{
      name: "First",
      commands: ["echo ž", "make \\\n test"],
      env_vars: variables ++ [%{name: "J", value: ""}],
      execution_time_limit: 125,
      priority: 70
    }

    second = %{name: "Second", env_vars: variables, priority: 60}

    %{
      request_token: "token",
      ppl_id: "pipeline",
      wf_id: "workflow",
      hook_id: "hook",
      project_id: "project",
      repository_id: "repository",
      deployment_target_id: "target",
      org_id: "organization",
      jobs: [Map.merge(job, first), Map.merge(job, second)]
    }
  end

  defp start(server) do
    {:ok, %{port: port}} = GrpcServerHelper.start_server_with_cleanup(server)
    "localhost:#{port}"
  end

  defp start(server, variable) do
    before = System.get_env(variable)
    System.put_env(variable, start(server))

    on_exit(fn ->
      if before, do: System.put_env(variable, before), else: System.delete_env(variable)
    end)

    :ok
  end

  defp answer(module, fields),
    do: Application.put_env(:block, :test_answer, Proto.deep_new!(module, fields))

  defp assert_requested(module, fields) do
    expected = module |> Proto.deep_new!(fields) |> module.encode()
    assert_receive {:request, ^expected}
  end
end
