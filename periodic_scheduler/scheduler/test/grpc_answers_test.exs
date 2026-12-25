defmodule Scheduler.Grpc.AnswersTest do
  @moduledoc """
  Callers decode the answers with their own copy of the messages, so the encoded bytes have to
  stay the same for the same data.
  """

  use ExUnit.Case

  alias InternalApi.PeriodicScheduler, as: API
  alias InternalApi.PeriodicScheduler.BulkUpsertAndPruneRequest.PeriodicDefinition
  alias InternalApi.PeriodicScheduler.Periodic.Parameter
  alias Scheduler.{FrontRepo, PeriodicsRepo}
  alias Scheduler.Periodics.Model.{Periodics, PeriodicsParam}
  alias Scheduler.PeriodicsTriggers.Model.{PeriodicsTriggers, PeriodicsTriggersParam}
  alias Scheduler.Workers.QuantumScheduler

  @grpc_port 50_061
  @mocks [
    Test.MockFeatureService,
    Test.MockProjectService,
    Test.MockRepositoryService,
    Test.MockWorkflowService
  ]

  @org "11111111-1111-4111-8111-111111111111"
  @other_org "11111111-1111-4111-8111-222222222222"
  @project "22222222-2222-4222-8222-222222222222"
  @user "33333333-3333-4333-8333-333333333333"
  @full "44444444-4444-4444-8444-444444444441"
  @empty "44444444-4444-4444-8444-444444444442"
  @plain "44444444-4444-4444-8444-444444444443"
  @manual "44444444-4444-4444-8444-444444444444"
  @unknown "44444444-4444-4444-8444-444444444449"
  @known_ids [@org, @other_org, @project, @user, @full, @empty, @plain, @manual, @unknown]

  @answers "fixtures/answers.exs" |> Path.expand(__DIR__) |> Code.eval_file() |> elem(0)

  @valid_parameter %Parameter{
    name: "VERSION",
    required: true,
    description: "Größe  ",
    default_value: "v1",
    options: ["v1", "", "  ", " v2 "],
    regex_pattern: "^v[0-9]+$",
    validate_input_format: true
  }

  @valid_persist %API.PersistRequest{
    name: "Nächtlich",
    description: "  every night ",
    recurring: true,
    organization_id: @org,
    project_name: "ignored",
    requester_id: @user,
    reference: "refs/heads/main",
    pipeline_file: ".semaphore/cron.yml",
    at: "15 3 * * MON-FRI",
    parameters: [@valid_parameter, %Parameter{name: "EMPTY", options: []}],
    project_id: @project,
    skip_scheduled_run_notifications: true
  }

  @valid_definition %PeriodicDefinition{
    name: "Bulk",
    recurring: true,
    reference: "refs/tags/v1",
    at: "@daily",
    pipeline_file: "cron.yml",
    parameters: [@valid_parameter],
    skip_manual_run_notifications: true
  }

  @valid_bulk %API.BulkUpsertAndPruneRequest{
    organization_id: @org,
    project_id: @project,
    requester_id: @user,
    periodics: [@valid_definition]
  }

  @valid_yaml """
  apiVersion: v1.2
  kind: Schedule
  metadata:
    name: From a file
  spec:
    project: Project 1
    recurring: true
    at: "0 0 * * *"
    reference:
      type: BRANCH
      name: main
    pipeline_file: .semaphore/cron.yml
    parameters:
    - name: VERSION
      required: true
      default_value: " v1 "
      options: ["v1", "", "  "]
  """

  @cases [
    # Describe
    describe_full: {:describe, %API.DescribeRequest{id: @full}},
    describe_unset_fields: {:describe, %API.DescribeRequest{id: @empty}},
    describe_unknown: {:describe, %API.DescribeRequest{id: @unknown}},
    describe_no_id: {:describe, %API.DescribeRequest{}},
    describe_invalid_id: {:describe, %API.DescribeRequest{id: "not-an-id"}},
    # Lists
    list_by_organization: {:list, %API.ListRequest{organization_id: @org}},
    list_by_project_and_date:
      {:list,
       %API.ListRequest{
         project_id: @project,
         order: :BY_CREATION_DATE_DESC,
         page: 2,
         page_size: 1
       }},
    list_by_requester: {:list, %API.ListRequest{organization_id: @org, requester_id: @user}},
    list_by_query: {:list, %API.ListRequest{organization_id: @org, query: "ä"}},
    list_past_the_end: {:list, %API.ListRequest{organization_id: @org, page: 9}},
    list_nothing: {:list, %API.ListRequest{organization_id: @other_org}},
    list_no_filter: {:list, %API.ListRequest{}},
    list_keyset_first_page:
      {:list_keyset, %API.ListKeysetRequest{organization_id: @org, page_size: 2}},
    list_keyset_by_date:
      {:list_keyset, %API.ListKeysetRequest{project_id: @project, order: :BY_CREATION_DATE_DESC}},
    list_keyset_nothing: {:list_keyset, %API.ListKeysetRequest{organization_id: @other_org}},
    list_keyset_no_filter: {:list_keyset, %API.ListKeysetRequest{}},
    # Triggers
    latest_triggers:
      {:latest_triggers, %API.LatestTriggersRequest{periodic_ids: [@full, @empty, @plain]}},
    latest_triggers_one: {:latest_triggers, %API.LatestTriggersRequest{periodic_ids: [@plain]}},
    latest_triggers_unknown:
      {:latest_triggers, %API.LatestTriggersRequest{periodic_ids: [@unknown]}},
    latest_triggers_no_ids: {:latest_triggers, %API.LatestTriggersRequest{}},
    history: {:history, %API.HistoryRequest{periodic_id: @full}},
    history_after:
      {:history,
       %API.HistoryRequest{
         periodic_id: @full,
         cursor_type: :AFTER,
         cursor_value: 1_700_000_300_000_001
       }},
    history_before:
      {:history,
       %API.HistoryRequest{
         periodic_id: @full,
         cursor_type: :BEFORE,
         cursor_value: 1_700_000_100_123_456
       }},
    history_by_branch:
      {:history,
       %API.HistoryRequest{
         periodic_id: @full,
         filters: %API.HistoryRequest.Filters{branch_name: "main"}
       }},
    history_by_file_and_user:
      {:history,
       %API.HistoryRequest{
         periodic_id: @full,
         filters: %API.HistoryRequest.Filters{pipeline_file: "cron.yml", triggered_by: @user}
       }},
    history_unknown: {:history, %API.HistoryRequest{periodic_id: @unknown}},
    history_no_id: {:history, %API.HistoryRequest{}},
    # Pause, unpause, delete and project id
    pause: {:pause, %API.PauseRequest{id: @plain, requester: @user}},
    pause_paused: {:pause, %API.PauseRequest{id: @full, requester: @user}},
    pause_unknown: {:pause, %API.PauseRequest{id: @unknown, requester: @user}},
    pause_no_id: {:pause, %API.PauseRequest{requester: @user}},
    pause_no_requester: {:pause, %API.PauseRequest{id: @plain}},
    unpause: {:unpause, %API.UnpauseRequest{id: @full, requester: @user}},
    unpause_active: {:unpause, %API.UnpauseRequest{id: @plain, requester: @user}},
    unpause_unknown: {:unpause, %API.UnpauseRequest{id: @unknown, requester: @user}},
    unpause_no_id: {:unpause, %API.UnpauseRequest{}},
    delete: {:delete, %API.DeleteRequest{id: @full, requester: @user}},
    delete_unknown: {:delete, %API.DeleteRequest{id: @unknown, requester: @user}},
    delete_no_id: {:delete, %API.DeleteRequest{}},
    project_id_by_id: {:get_project_id, %API.GetProjectIdRequest{periodic_id: @plain}},
    project_id_by_name:
      {:get_project_id,
       %API.GetProjectIdRequest{organization_id: @org, project_name: "Project 1"}},
    project_id_unknown_name:
      {:get_project_id, %API.GetProjectIdRequest{organization_id: @org, project_name: "Grün"}},
    project_id_unknown_id: {:get_project_id, %API.GetProjectIdRequest{periodic_id: @unknown}},
    project_id_no_arguments: {:get_project_id, %API.GetProjectIdRequest{}},
    # Persist
    persist_new: {:persist, @valid_persist},
    persist_new_paused: {:persist, %{@valid_persist | state: :PAUSED}},
    persist_new_active: {:persist, %{@valid_persist | state: :ACTIVE}},
    persist_new_not_recurring:
      {:persist, %{@valid_persist | recurring: false, at: "", parameters: []}},
    persist_existing: {:persist, %{@valid_persist | id: @full, description: "", state: :ACTIVE}},
    persist_wrong_cron: {:persist, %{@valid_persist | at: "61 * * * *"}},
    persist_cron_words: {:persist, %{@valid_persist | at: "every day"}},
    persist_no_cron: {:persist, %{@valid_persist | at: ""}},
    persist_no_name: {:persist, %{@valid_persist | name: ""}},
    persist_blank_name: {:persist, %{@valid_persist | name: "   "}},
    persist_no_reference: {:persist, %{@valid_persist | reference: ""}},
    persist_no_file: {:persist, %{@valid_persist | pipeline_file: " "}},
    persist_nothing_set:
      {:persist, %{@valid_persist | name: "", reference: "", pipeline_file: ""}},
    persist_taken_name: {:persist, %{@valid_persist | name: "Plain"}},
    persist_no_organization: {:persist, %{@valid_persist | organization_id: ""}},
    persist_no_project: {:persist, %{@valid_persist | project_id: ""}},
    persist_unknown_project: {:persist, %{@valid_persist | project_id: @unknown}},
    persist_invalid_project: {:persist, %{@valid_persist | project_id: "not-an-id"}},
    persist_no_requester: {:persist, %{@valid_persist | requester_id: ""}},
    persist_wrong_pattern:
      {:persist, %{@valid_persist | parameters: [%{@valid_parameter | regex_pattern: "^(v"}]}},
    persist_wrong_default:
      {:persist, %{@valid_persist | parameters: [%{@valid_parameter | default_value: "x"}]}},
    persist_parameter_without_name:
      {:persist, %{@valid_persist | parameters: [%{@valid_parameter | name: ""}]}},
    # Many at once
    bulk: {:bulk_upsert_and_prune, @valid_bulk},
    bulk_paused_and_existing:
      {:bulk_upsert_and_prune,
       %{
         @valid_bulk
         | periodics: [
             %{@valid_definition | state: :PAUSED},
             %{@valid_definition | id: @full, name: "Renamed", state: :ACTIVE}
           ]
       }},
    bulk_unknown_state:
      {:bulk_upsert_and_prune, %{@valid_bulk | periodics: [%{@valid_definition | state: 99}]}},
    bulk_nothing: {:bulk_upsert_and_prune, %{@valid_bulk | periodics: []}},
    bulk_no_project: {:bulk_upsert_and_prune, %{@valid_bulk | project_id: ""}},
    bulk_no_name:
      {:bulk_upsert_and_prune, %{@valid_bulk | periodics: [%{@valid_definition | name: ""}]}},
    bulk_wrong_cron:
      {:bulk_upsert_and_prune, %{@valid_bulk | periodics: [%{@valid_definition | at: "* *"}]}},
    bulk_wrong_pattern:
      {:bulk_upsert_and_prune,
       %{
         @valid_bulk
         | periodics: [
             @valid_definition,
             %{
               @valid_definition
               | name: "Second",
                 parameters: [%{@valid_parameter | regex_pattern: "[a"}]
             }
           ]
       }},
    bulk_same_name:
      {:bulk_upsert_and_prune, %{@valid_bulk | periodics: [@valid_definition, @valid_definition]}},
    bulk_foreign_id:
      {:bulk_upsert_and_prune, %{@valid_bulk | periodics: [%{@valid_definition | id: @unknown}]}},
    # From a file
    apply:
      {:apply,
       %API.ApplyRequest{requester_id: @user, organization_id: @org, yml_definition: @valid_yaml}},
    apply_unknown_project:
      {:apply,
       %API.ApplyRequest{
         requester_id: @user,
         organization_id: @other_org,
         yml_definition: @valid_yaml
       }},
    apply_wrong_cron:
      {:apply,
       %API.ApplyRequest{
         requester_id: @user,
         organization_id: @org,
         yml_definition: String.replace(@valid_yaml, "0 0 * * *", "0 25 * * *")
       }},
    apply_empty: {:apply, %API.ApplyRequest{requester_id: @user, organization_id: @org}},
    apply_no_yaml: {:apply, %API.ApplyRequest{organization_id: @org, yml_definition: "a: b: c"}},
    apply_list: {:apply, %API.ApplyRequest{organization_id: @org, yml_definition: "- a"}},
    apply_number: {:apply, %API.ApplyRequest{organization_id: @org, yml_definition: "1"}},
    apply_unknown_version:
      {:apply, %API.ApplyRequest{organization_id: @org, yml_definition: "apiVersion: v9"}},
    apply_no_version:
      {:apply, %API.ApplyRequest{organization_id: @org, yml_definition: "kind: Schedule"}},
    apply_wrong_types:
      {:apply,
       %API.ApplyRequest{
         organization_id: @org,
         yml_definition: String.replace(@valid_yaml, "recurring: true", "recurring: 1")
       }},
    apply_missing_and_unknown_fields:
      {:apply,
       %API.ApplyRequest{
         organization_id: @org,
         yml_definition:
           String.replace(@valid_yaml, "    project: Project 1\n", "    projekt: x\n")
       }},
    apply_wrong_reference_type:
      {:apply,
       %API.ApplyRequest{
         organization_id: @org,
         yml_definition: String.replace(@valid_yaml, "type: BRANCH", "type: BRÄNCH")
       }},
    # Run now
    run_now: {:run_now, %API.RunNowRequest{id: @plain, requester: @user}},
    run_now_with_values:
      {:run_now,
       %API.RunNowRequest{
         id: @plain,
         requester: @user,
         reference: "refs/tags/v2",
         pipeline_file: "other.yml",
         parameter_values: [
           %API.ParameterValue{name: "OPTIONAL", value: "  Größe  "},
           %API.ParameterValue{name: "UNKNOWN", value: "x"}
         ]
       }},
    run_now_wrong_value:
      {:run_now,
       %API.RunNowRequest{
         id: @plain,
         requester: @user,
         parameter_values: [%API.ParameterValue{name: "VERSION", value: "latest"}]
       }},
    run_now_long_value:
      {:run_now,
       %API.RunNowRequest{
         id: @plain,
         requester: @user,
         parameter_values: [
           %API.ParameterValue{name: "VERSION", value: String.duplicate("v", 4_097)}
         ]
       }},
    run_now_no_value:
      {:run_now, %API.RunNowRequest{id: @manual, requester: @user, reference: "main"}},
    run_now_no_reference: {:run_now, %API.RunNowRequest{id: @empty, requester: @user}},
    run_now_unknown: {:run_now, %API.RunNowRequest{id: @unknown, requester: @user}},
    run_now_no_id: {:run_now, %API.RunNowRequest{requester: @user}},
    run_now_no_requester: {:run_now, %API.RunNowRequest{id: @plain}},
    # Version
    version: {:version, %API.VersionRequest{}}
  ]

  @run_now %API.RunNowRequest{id: @plain, requester: @user}
  @run_now_errors [
    project_not_found: {:mock_project_service_response, "not_found"},
    project_failed: {:mock_project_service_response, "failed_precondition"},
    revision_not_found: {:mock_repository_service_response, "not_found"},
    revision_failed: {:mock_repository_service_response, "failed_precondition"},
    revision_unavailable: {:mock_repository_service_response, "unavailable"},
    workflow_refused: {:mock_workflow_service_response, "invalid_argument"},
    workflow_queue_full: {:mock_workflow_service_response, "resource_exhausted"}
  ]

  setup_all do
    GRPC.Server.start(@mocks, @grpc_port)
    on_exit(fn -> GRPC.Server.stop(@mocks) end)
  end

  setup do
    Test.Helpers.truncate_db()
    start_supervised!(QuantumScheduler)

    Test.Helpers.put_settings(
      feature_api_grpc_endpoint: "localhost:#{@grpc_port}",
      projecthub_api_grpc_endpoint: "localhost:#{@grpc_port}",
      repositoryhub_grpc_endpoint: "localhost:#{@grpc_port}",
      workflow_api_grpc_endpoint: "localhost:#{@grpc_port}",
      mock_feature_service_response: "just_run",
      mock_project_service_response: "ok",
      mock_repository_service_response: "ok",
      mock_workflow_service_response: "ok"
    )

    insert_project()
    insert_periodics()
    insert_triggers()

    :ok
  end

  test "every case has an answer, and every answer a case" do
    names =
      Keyword.keys(@cases) ++ Enum.map(@run_now_errors, fn {name, _} -> :"run_now_#{name}" end)

    assert Enum.sort(names) == @answers |> Map.keys() |> Enum.sort()
  end

  for {name, {rpc, _request}} <- @cases do
    test "#{rpc}: #{name}" do
      {rpc, request} = Keyword.fetch!(@cases, unquote(name))
      assert answer(rpc, request) == @answers[unquote(name)]
    end
  end

  for {name, {key, value}} <- @run_now_errors do
    test "run_now: #{name}" do
      Application.put_env(:scheduler, unquote(key), unquote(value))
      assert answer(:run_now, @run_now) == @answers[unquote(:"run_now_#{name}")]
    end
  end

  test "a state or an order that nobody knows is refused" do
    for {rpc, request} <- [
          persist: %{@valid_persist | state: 99},
          list: %API.ListRequest{organization_id: @org, order: 7},
          list_keyset: %API.ListKeysetRequest{organization_id: @org, order: 7}
        ],
        do: assert_raise(FunctionClauseError, fn -> answer(rpc, request) end)
  end

  # The bytes of a request go in and the bytes of an answer come out, as they do for a caller
  defp answer(rpc, request) do
    module = request.__struct__

    answer =
      apply(Scheduler.Grpc.Server, rpc, [request |> module.encode() |> module.decode(), nil])

    answer |> stable() |> answer.__struct__.encode()
  end

  # Ids, page tokens and times that differ in every run
  defp stable(time = %Google.Protobuf.Timestamp{seconds: seconds}) when seconds > 1_750_000_000,
    do: %{time | seconds: 1, nanos: 0}

  defp stable(answer = %API.ListKeysetResponse{}) do
    answer
    |> Map.update!(:next_page_token, &readable_token/1)
    |> Map.update!(:prev_page_token, &readable_token/1)
    |> Map.update!(:periodics, &stable/1)
  end

  # They come in the order in which the database deletes them
  defp stable(answer = %API.BulkUpsertAndPruneResponse{}),
    do: answer |> Map.update!(:deleted_ids, &Enum.sort/1) |> stable_fields()

  defp stable(message = %_module{}), do: stable_fields(message)

  defp stable(list) when is_list(list), do: Enum.map(list, &stable/1)

  defp stable(<<_::64, "-", _::32, "-", _::32, "-", _::32, "-", _::96>> = id)
       when id not in @known_ids,
       do: "generated"

  # Their details are written by a library
  for text <- ["#Ecto.Changeset<", "%Ecto.Query.CastError{"],
      do: defp(stable(unquote(text) <> _), do: unquote(text))

  defp stable(value), do: value

  defp stable_fields(message = %module{}) do
    values = message |> Map.from_struct() |> Map.new(fn {key, value} -> {key, stable(value)} end)
    Map.merge(message, Map.take(values, message_fields(module)))
  end

  defp message_fields(module),
    do: Enum.map(module.__message_props__().field_props, fn {_, prop} -> prop.name_atom end)

  defp readable_token(""), do: ""

  defp readable_token(token) do
    token |> Base.url_decode64!() |> :erlang.binary_to_term([:safe]) |> Enum.sort() |> inspect()
  end

  defp insert_project do
    FrontRepo.query!(
      "INSERT INTO projects(id, name, organization_id, creator_id) VALUES ('#{@project}', 'Project 1', '#{@org}', '#{@user}')"
    )
  end

  defp insert_periodics do
    PeriodicsRepo.insert!(%Periodics{
      id: @full,
      requester_id: @user,
      organization_id: @org,
      name: "Täglich",
      description: "Text with  spaces ",
      project_name: "Project 1",
      project_id: @project,
      reference: "refs/heads/main",
      at: "0 0 * * *",
      pipeline_file: "cron.yml",
      recurring: true,
      paused: true,
      pause_toggled_by: @user,
      pause_toggled_at: ~U[2023-11-14 22:13:20.123456Z],
      skip_scheduled_run_notifications: true,
      skip_manual_run_notifications: true,
      parameters: [
        %PeriodicsParam{
          name: "VERSION",
          description: "",
          required: true,
          options: ["v1", "", "  ", " v2 "],
          default_value: " v1 ",
          regex_pattern: "^v\\d$",
          validate_input_format: true
        },
        %PeriodicsParam{name: "PLAIN", required: false}
      ],
      inserted_at: ~N[2023-11-14 22:13:20.000001],
      updated_at: ~N[2023-11-15 00:00:00.999999]
    })

    # The columns allow it, and tasks from older versions have it
    PeriodicsRepo.insert!(%Periodics{
      id: @empty,
      requester_id: @user,
      organization_id: @org,
      name: "Empty",
      project_name: "Project 1",
      project_id: @project,
      recurring: false,
      inserted_at: ~N[2023-11-14 22:13:21.000000],
      updated_at: ~N[2023-11-14 22:13:21.000000]
    })

    PeriodicsRepo.insert!(%Periodics{
      id: @plain,
      requester_id: @user,
      organization_id: @org,
      name: "Plain",
      project_name: "Project 1",
      project_id: @project,
      reference: "refs/heads/main",
      at: "*/5 * * * *",
      pipeline_file: "cron.yml",
      recurring: true,
      parameters: [
        %PeriodicsParam{
          name: "VERSION",
          required: true,
          default_value: "v1",
          regex_pattern: "^v\\d$",
          validate_input_format: true
        },
        %PeriodicsParam{name: "OPTIONAL", required: false}
      ],
      inserted_at: ~N[2023-11-14 22:13:22.500000],
      updated_at: ~N[2023-11-14 22:13:22.500000]
    })

    PeriodicsRepo.insert!(%Periodics{
      id: @manual,
      requester_id: @project,
      organization_id: @org,
      name: "By hand",
      project_name: "Project 1",
      project_id: @project,
      pipeline_file: "cron.yml",
      recurring: false,
      parameters: [%PeriodicsParam{name: "TARGET", required: true, default_value: ""}],
      inserted_at: ~N[2023-11-14 22:13:23.000000],
      updated_at: ~N[2023-11-14 22:13:23.000000]
    })
  end

  defp insert_triggers do
    insert_trigger(~U[2023-11-14 22:15:00.123456Z], %{
      scheduling_status: "passed",
      scheduled_workflow_id: @project,
      scheduled_at: ~U[2023-11-14 22:15:01.000000Z],
      attempts: 1,
      parameter_values: [
        %PeriodicsTriggersParam{name: "VERSION", value: " v1 "},
        %PeriodicsTriggersParam{name: "EMPTY", value: ""},
        %PeriodicsTriggersParam{name: "UNSET"}
      ]
    })

    insert_trigger(~U[2023-11-14 22:16:40.000000Z], %{
      reference: "main",
      scheduling_status: "failed",
      scheduled_at: ~U[2023-11-14 22:16:41.999999Z],
      error_description: "%{code: :INVALID_ARGUMENT, message: \"Größe\"}",
      run_now_requester_id: @user,
      attempts: 7
    })

    insert_trigger(~U[2023-11-14 22:18:20.000001Z], %{
      reference: "refs/tags/v1",
      pipeline_file: "other.yml",
      scheduling_status: "running"
    })

    insert_trigger(~U[2023-11-14 22:18:21.000000Z], %{
      periodic_id: @plain,
      scheduling_status: "running"
    })
  end

  defp insert_trigger(triggered_at, fields) do
    %PeriodicsTriggers{
      periodic_id: @full,
      triggered_at: triggered_at,
      project_id: @project,
      reference: "refs/heads/main",
      pipeline_file: "cron.yml",
      recurring: true,
      inserted_at: DateTime.to_naive(triggered_at),
      updated_at: DateTime.to_naive(triggered_at)
    }
    |> Map.merge(fields)
    |> PeriodicsRepo.insert!()
  end
end
