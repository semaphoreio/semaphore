defmodule Gofer.Grpc.MessagesTest do
  @moduledoc """
  What is stored for a request, and what is filled in where a value is missing, on the way in and
  out. Neither may change with the libraries, because other services and stored rows rely on it.
  """
  use ExUnit.Case

  alias Gofer.Actions
  alias Gofer.EctoRepo
  alias Gofer.Grpc.{RequestParser, ResponseFormatter}
  alias Gofer.PlumberClient.RequestFormatter
  alias Gofer.SwitchTrigger.Engine.SwitchTriggerSupervisor
  alias Google.Protobuf.Timestamp
  alias InternalApi.Plumber.EnvVariable, as: Variable
  alias InternalApi.Plumber.ScheduleExtensionRequest

  alias InternalApi.Gofer.{
    AutoTriggerCond,
    CreateRequest,
    DescribeResponse,
    EnvVariable,
    ListTriggerEventsResponse,
    ParamEnvVar,
    PipelineDoneRequest,
    ResponseStatus,
    Target,
    TargetDescription,
    TriggerEvent,
    TriggerRequest
  }

  setup do
    EctoRepo.query!("truncate table switches cascade")
    :ok
  end

  describe "a request to create a switch" do
    test "is parsed to maps with the declared fields only" do
      request = receive_request(%CreateRequest{pipeline_id: "p", targets: [%Target{name: "a"}]})
      assert {:ok, switch, [target]} = RequestParser.parse(request)

      assert switch == %{
               "ppl_id" => "p",
               "branch_name" => "",
               "prev_ppl_artefact_ids" => [],
               "label" => "",
               "git_ref_type" => "branch",
               "project_id" => "",
               "commit_sha" => "",
               "working_dir" => "",
               "commit_range" => "",
               "yml_file_name" => "",
               "pr_base" => "",
               "pr_sha" => ""
             }

      assert target == %{
               "name" => "a",
               "pipeline_path" => "",
               "auto_trigger_on" => [],
               "parameter_env_vars" => [],
               "auto_promote_when" => "",
               "deployment_target" => ""
             }
    end

    test "is stored without other keys, and only empty text is stored as nothing" do
      targets = [
        %Target{
          name: "production",
          pipeline_path: "prod.yml",
          auto_promote_when: " branch = 'x' ",
          auto_trigger_on: [
            %AutoTriggerCond{result: "passed", branch: ["", "  ", "^main$"], labels: ["v 1"]},
            %AutoTriggerCond{result: "failed", result_reason: "test", label_patterns: [".*"]}
          ],
          parameter_env_vars: [
            %ParamEnvVar{name: "A", required: true, options: ["", "1", " "], default_value: " "},
            %ParamEnvVar{name: "B", description: "é"}
          ]
        },
        %Target{name: "x", pipeline_path: "x.yml", auto_promote_when: "  "}
      ]

      assert {:ok, _message} =
               store(%CreateRequest{
                 pipeline_id: UUID.uuid4(),
                 targets: targets,
                 git_ref_type: :PR,
                 label: "12",
                 branch_name: " main ",
                 prev_ppl_artefact_ids: ["a", "", " "],
                 commit_sha: "  "
               })

      assert [switch] = stored("switches")

      assert Map.drop(switch, ~w(id ppl_id)) == %{
               "branch_name" => " main ",
               "commit_range" => nil,
               "commit_sha" => "  ",
               "git_ref_type" => "pr",
               "label" => "12",
               "ppl_done" => false,
               "ppl_result" => nil,
               "ppl_result_reason" => nil,
               "pr_base" => nil,
               "pr_sha" => nil,
               "prev_ppl_artefact_ids" => ["a", " "],
               "project_id" => nil,
               "working_dir" => nil,
               "yml_file_name" => nil
             }

      assert [production, x] = stored("targets")

      assert Map.drop(production, ~w(id switch_id)) == %{
               "name" => "production",
               "pipeline_path" => "prod.yml",
               "deployment_target" => nil,
               "auto_promote_when" => " branch = 'x' ",
               "auto_trigger_on" => [
                 %{
                   "result" => "passed",
                   "result_reason" => "",
                   "branch" => ["", "  ", "^main$"],
                   "labels" => ["v 1"],
                   "label_patterns" => []
                 },
                 %{
                   "result" => "failed",
                   "result_reason" => "test",
                   "branch" => [],
                   "labels" => [],
                   "label_patterns" => [".*"]
                 }
               ],
               "parameter_env_vars" => %{
                 "A" => %{
                   "name" => "A",
                   "options" => ["", "1", " "],
                   "required" => true,
                   "default_value" => " ",
                   "description" => ""
                 },
                 "B" => %{
                   "name" => "B",
                   "options" => [],
                   "required" => false,
                   "default_value" => "",
                   "description" => "é"
                 }
               }
             }

      assert %{
               "auto_promote_when" => "  ",
               "auto_trigger_on" => [],
               "parameter_env_vars" => empty
             } = x

      assert empty == %{}
    end

    test "with a type that isn't known is refused" do
      # field 7 with 9
      request = CreateRequest.decode(<<7 * 8, 9>>)
      assert {:error, {:missing_required_keys, {:error, _error}}} = RequestParser.parse(request)
    end
  end

  test "the result of a pipeline is parsed" do
    request = receive_request(%PipelineDoneRequest{switch_id: "s", result: "passed"})
    assert RequestParser.parse(request) == {:ok, "s", "passed", ""}
  end

  describe "a request to promote" do
    test "has the declared fields" do
      request =
        receive_request(%TriggerRequest{
          switch_id: "s",
          triggered_by: "u",
          env_variables: [%EnvVariable{name: "A", value: ""}]
        })

      assert {:ok, params} = RequestParser.parse(request)
      assert %{switch_id: "s", target_name: "", triggered_by: "u", request_token: ""} = params
      assert %{override: false, env_variables: [%{name: "A", value: ""}]} = params
    end

    test "is stored with the values as they came, then the defaults by name" do
      start_supervised!(SwitchTriggerSupervisor)
      switch_id = UUID.uuid4()

      parameters =
        for name <- ~w(A B C D),
            do: %ParamEnvVar{name: name, required: true, default_value: "d" <> name}

      assert {:ok, _message} =
               store(
                 %CreateRequest{
                   pipeline_id: UUID.uuid4(),
                   label: "main",
                   branch_name: "main",
                   targets: [
                     %Target{name: "x", pipeline_path: "x.yml", parameter_env_vars: parameters}
                   ]
                 },
                 switch_id
               )

      request =
        receive_request(%TriggerRequest{
          switch_id: switch_id,
          target_name: "x",
          triggered_by: "user",
          override: true,
          request_token: "token",
          env_variables: [
            %EnvVariable{name: "D", value: " "},
            %EnvVariable{name: "B", value: "é"}
          ]
        })

      assert {:ok, params} = RequestParser.parse(request)
      assert {:ok, {:OK, _message}} = Actions.trigger(params)

      assert [trigger] = Enum.filter(stored("switch_triggers"), &(&1["request_token"] == "token"))

      assert %{"target_names" => ["x"], "triggered_by" => "user", "override" => true} = trigger

      assert trigger["env_vars_for_target"] == %{
               "x" => [
                 %{"name" => "D", "value" => " "},
                 %{"name" => "B", "value" => "é"},
                 %{"name" => "A", "value" => "dA"},
                 %{"name" => "C", "value" => "dC"}
               ]
             }
    end
  end

  describe "a request to run a pipeline" do
    test "is filled in" do
      params = %{
        ppl_id: "p",
        file_path: nil,
        request_token: "t",
        prev_ppl_artefact_ids: nil,
        env_variables: [%{"name" => "A", "value" => nil}, %{name: "B", value: "é"}],
        promoted_by: "",
        auto_promoted: nil,
        not_a_field: 1
      }

      assert {:ok, request} = RequestFormatter.form_schedule_extension_request(params)
      assert request.file_path == ""
      assert request.prev_ppl_artefact_ids == []
      assert request.auto_promoted == false
      assert request.secret_names == []
      assert [%{name: "A", value: ""}, %{name: "B", value: "é"}] = request.env_variables

      assert ScheduleExtensionRequest.encode(request) ==
               ScheduleExtensionRequest.encode(%ScheduleExtensionRequest{
                 ppl_id: "p",
                 request_token: "t",
                 env_variables: [%Variable{name: "A"}, %Variable{name: "B", value: "é"}]
               })
    end

    test "with a value of a wrong type is an error" do
      for params <- [%{ppl_id: 1}, %{auto_promoted: "yes"}, %{env_variables: [%{"name" => 1}]}] do
        assert {:error, error} = RequestFormatter.form_schedule_extension_request(params)
        assert Exception.message(error) =~ "Expected"
      end
    end
  end

  describe "an answer" do
    test "about promotions is filled in" do
      events = [
        %{
          target_name: "x",
          triggered_at: ~U[2026-01-02 03:04:05.678901Z],
          auto_triggered: false,
          triggered_by: "user",
          override: nil,
          processed: true,
          processing_result: "failed",
          scheduled_at: ~U[2026-01-02 03:04:06Z],
          scheduled_pipeline_id: "p",
          error_response: "refused",
          env_variables: [%{"name" => "A", "value" => "1"}]
        },
        %{
          target_name: "x",
          triggered_at: ~U[2026-01-02 03:04:05Z],
          auto_triggered: true,
          triggered_by: nil,
          override: false,
          processed: nil,
          processing_result: nil,
          scheduled_at: nil,
          scheduled_pipeline_id: nil,
          error_response: nil,
          env_variables: nil
        }
      ]

      page = %{
        page_number: 1,
        page_size: 2,
        total_entries: 2,
        total_pages: 1,
        trigger_events: events
      }

      expected = %ListTriggerEventsResponse{
        response_status: %ResponseStatus{code: :OK, message: ""},
        page_number: 1,
        page_size: 2,
        total_entries: 2,
        total_pages: 1,
        trigger_events: [
          %TriggerEvent{
            target_name: "x",
            triggered_at: %Timestamp{seconds: 1_767_323_045, nanos: 678_901_000},
            triggered_by: "user",
            processed: true,
            processing_result: :FAILED,
            scheduled_at: %Timestamp{seconds: 1_767_323_046, nanos: 0},
            scheduled_pipeline_id: "p",
            error_response: "refused",
            env_variables: [%EnvVariable{name: "A", value: "1"}]
          },
          %TriggerEvent{
            target_name: "x",
            triggered_at: %Timestamp{seconds: 1_767_323_045, nanos: 0},
            auto_triggered: true,
            processing_result: :PASSED,
            scheduled_at: %Timestamp{seconds: 0, nanos: 0}
          }
        ]
      }

      assert_answer({:ok, page}, :list_triggers, expected)
    end

    test "about a switch is filled in" do
      description = %{
        switch_id: "s",
        ppl_id: "p",
        pipeline_done: nil,
        pipeline_result: "",
        pipeline_result_reason: "",
        targets: [
          %{
            name: "x",
            pipeline_path: "x.yml",
            deployment_target: nil,
            trigger_events: [],
            auto_trigger_on: [%{"result" => "passed", "branch" => [""]}],
            parameter_env_vars: [%{name: "A", options: ["1"], default_value: nil}]
          },
          %{name: "y", auto_trigger_on: nil, parameter_env_vars: []}
        ]
      }

      expected = %DescribeResponse{
        response_status: %ResponseStatus{code: :OK, message: ""},
        switch_id: "s",
        ppl_id: "p",
        targets: [
          %TargetDescription{
            name: "x",
            pipeline_path: "x.yml",
            auto_trigger_on: [%AutoTriggerCond{result: "passed", branch: [""]}],
            parameter_env_vars: [%ParamEnvVar{name: "A", options: ["1"]}]
          },
          %TargetDescription{name: "y"}
        ]
      }

      assert_answer({:ok, description}, :describe, expected)
    end

    test "with an error that isn't text has it as printed" do
      for {error, text} <- [
            {"text", "text"},
            {:timeout, ":timeout"},
            {{:grpc_error, "x"}, ~s({:grpc_error, "x"})},
            {%{a: [1, nil]}, "%{a: [1, nil]}"},
            {{:error, "x"}, "x"},
            {{:error, {:error, "x"}}, ~s({:error, "x"})}
          ],
          method <- [:create, :pipeline_done, :trigger, :list_triggers, :describe] do
        answer = ResponseFormatter.form_response({:error, error}, method)
        assert %{message: ^text} = answer.response_status
        assert %{response_status: %{code: :BAD_PARAM}} = receive_request(answer)
      end
    end
  end

  # The answer as it is sent, and as the other side reads it
  defp assert_answer(result, method, expected) do
    answer = ResponseFormatter.form_response(result, method)
    assert answer.__struct__.encode(answer) == expected.__struct__.encode(expected)
    assert receive_request(answer) == receive_request(expected)
  end

  defp receive_request(message = %module{}), do: message |> module.encode() |> module.decode()

  defp store(request, id \\ UUID.uuid4()) do
    assert {:ok, switch, targets} = request |> receive_request() |> RequestParser.parse()
    Actions.persist_switch_and_targets_def(Map.put(switch, "id", id), targets)
  end

  defp stored(table) do
    %{rows: rows} =
      EctoRepo.query!("""
      SELECT (to_jsonb(t) - 'inserted_at' - 'updated_at')::text FROM #{table} t ORDER BY inserted_at
      """)

    Enum.map(rows, fn [row] -> Jason.decode!(row) end)
  end
end
