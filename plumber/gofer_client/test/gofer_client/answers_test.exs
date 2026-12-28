defmodule GoferClient.AnswersTest do
  use ExUnit.Case, async: false

  alias InternalApi.Gofer.{CreateRequest, CreateResponse}
  alias InternalApi.Gofer.{PipelineDoneRequest, PipelineDoneResponse}
  alias InternalApi.Gofer.DeploymentTargets.{VerifyRequest, VerifyResponse}
  alias Plumber.Proto
  alias Test.Support.GrpcServerHelper

  defmodule Switches do
    use GRPC.Server, service: InternalApi.Gofer.Switch.Service, codecs: [Plumber.Grpc.Messages]

    def create(request, _stream), do: answer(request)
    def pipeline_done(request, _stream), do: answer(request)

    defp answer(request) do
      send(:answers_test, {:request, request.__struct__.encode(request)})
      Application.get_env(:gofer_client, :answer)
    end
  end

  defmodule Targets do
    use GRPC.Server, service: InternalApi.Gofer.DeploymentTargets.DeploymentTargets.Service, codecs: [Plumber.Grpc.Messages]

    def verify(request, _stream) do
      send(:answers_test, {:request, request.__struct__.encode(request)})
      Application.get_env(:gofer_client, :answer)
    end
  end

  setup do
    Process.register(self(), :answers_test)
    url = System.get_env("INTERNAL_API_URL_GOFER")
    on_exit(fn -> if url, do: System.put_env("INTERNAL_API_URL_GOFER", url) end)
  end

  test "each answer to the creation of a switch" do
    start(Switches)

    for {code, expected} <- [
          OK: {:ok, "switch"},
          BAD_PARAM: {:error, "text"},
          MALFORMED: {:error, {:malformed, "text"}},
          NOT_FOUND: :invalid,
          RESULT_CHANGED: :invalid,
          RESULT_REASON_CHANGED: :invalid
        ] do
      answer(CreateResponse, response_status: status(code), switch_id: "switch")

      assert {code, expected} == {code, %{"promotions" => []} |> create() |> without_message()}
    end

    answer(CreateResponse, switch_id: "switch")
    assert :invalid == %{"promotions" => []} |> create() |> without_message()

    answer(CreateResponse, response_status: status(99))
    assert :invalid == %{"promotions" => []} |> create() |> without_message()
  end

  test "each answer to the end of a pipeline" do
    start(Switches)

    for {code, expected} <- [
          OK: {:ok, "text"},
          BAD_PARAM: {:error, "text"},
          MALFORMED: :invalid,
          NOT_FOUND: {:error, "text"},
          RESULT_CHANGED: {:error, "text"},
          RESULT_REASON_CHANGED: {:error, "text"}
        ] do
      answer(PipelineDoneResponse, response_status: status(code))

      assert {code, expected} == {code, done() |> without_message()}
    end
  end

  test "each answer to the question for access to a target" do
    start(Targets)

    for {status, expected} <- [
          SYNCING_TARGET: {:error, :syncing_target},
          ACCESS_GRANTED: {:ok, :access_granted},
          BANNED_SUBJECT: {:error, :banned_subject},
          BANNED_OBJECT: {:error, :banned_object},
          CORDONED_TARGET: {:error, :cordoned_target},
          CORRUPTED_TARGET: {:error, :corrupted_target}
        ] do
      answer(VerifyResponse, status: status)

      assert {status, expected} == {status, verify("branch")}
    end

    answer(VerifyResponse, status: 99)
    assert :invalid == verify("branch") |> without_message()
  end

  test "all fields of the requests" do
    start(Switches)
    answer(CreateResponse, response_status: status(:OK), switch_id: "switch")

    promotion = %{
      "name" => "Production",
      "pipeline_file" => "production.yml",
      "deployment_target" => "target",
      "auto_promote_on" => [
        %{
          "result" => "passed",
          "result_reason" => "test",
          "branch" => ["master", "^v.*"],
          "labels" => ["a"]
        }
      ],
      "parameters" => %{
        "env_vars" => [
          %{"name" => "A", "description" => "ž", "options" => ["1", "2"], "default_value" => "1"},
          %{"name" => "B", "required" => false}
        ]
      },
      "auto_promote" => %{"when" => "branch = 'master'"}
    }

    assert {:ok, "switch"} = create(%{"promotions" => [promotion, %{"name" => "Empty"}]})

    assert_requested(CreateRequest, %{
      pipeline_id: "pipeline",
      prev_ppl_artefact_ids: ["artefact"],
      branch_name: "master",
      label: "master",
      git_ref_type: :PR,
      project_id: "project",
      commit_sha: "1234",
      working_dir: ".semaphore",
      commit_range: "1...2",
      yml_file_name: "semaphore.yml",
      pr_base: "base",
      pr_sha: "5678",
      targets: [
        %{
          name: "Production",
          pipeline_path: "production.yml",
          deployment_target: "target",
          auto_trigger_on: [
            %{
              result: "passed",
              result_reason: "test",
              branch: ["master", "^v.*"],
              labels: ["a"]
            }
          ],
          parameter_env_vars: [
            %{
              name: "A",
              description: "ž",
              options: ["1", "2"],
              default_value: "1",
              required: true
            },
            %{name: "B", required: false}
          ],
          auto_promote_when: "branch = 'master'"
        },
        %{name: "Empty"}
      ]
    })

    answer(PipelineDoneResponse, response_status: status(:OK))
    assert {:ok, "text"} = done()

    assert_requested(PipelineDoneRequest, %{
      switch_id: "switch",
      result: "passed",
      result_reason: "test"
    })
  end

  test "each type of reference in the question for access" do
    start(Targets)
    answer(VerifyResponse, status: :ACCESS_GRANTED)

    for {type, name} <- [{"branch", :BRANCH}, {"tag", :TAG}, {"pr", :PR}] do
      assert {:ok, :access_granted} = verify(type)

      assert_requested(VerifyRequest, %{
        target_id: "target",
        triggerer: "user",
        git_ref_type: name,
        git_ref_label: "master"
      })
    end

    assert {:error, _not_a_type} = verify("commit")
  end

  defp create(definition) do
    GoferClient.create_switch(definition, "pipeline", ["artefact"], %{
      "branch_name" => "master",
      "label" => "master",
      "git_ref_type" => "pr",
      "project_id" => "project",
      "commit_sha" => "1234",
      "working_dir" => ".semaphore",
      "commit_range" => "1...2",
      "yml_file_name" => "semaphore.yml",
      "pr_base" => "base",
      "pr_sha" => "5678"
    })
  end

  defp done, do: GoferClient.pipeline_done("switch", "passed", "test")
  defp verify(type), do: GoferClient.verify_deployment_target_access("target", "user", type, "master")

  defp status(code), do: %{code: code, message: "text"}

  # What is logged and returned as it is
  defp without_message({:error, %{__struct__: _}}), do: :invalid
  defp without_message(result), do: result

  defp answer(module, fields),
    do: Application.put_env(:gofer_client, :answer, Proto.deep_new!(module, fields))

  defp start(server) do
    {:ok, %{port: port}} = GrpcServerHelper.start_server_with_cleanup(server)
    GrpcServerHelper.setup_service_url("INTERNAL_API_URL_GOFER", port)
  end

  defp assert_requested(module, fields) do
    expected = module |> Proto.deep_new!(fields) |> module.encode()
    assert_receive {:request, ^expected}
  end
end
