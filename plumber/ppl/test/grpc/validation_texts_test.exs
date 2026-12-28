defmodule Ppl.Grpc.ValidationTextsTest do
  @moduledoc """
  The texts for pipeline files that aren't valid. Users read them, and they are searched for the
  kind of the error.
  """
  use Ppl.IntegrationCase

  alias InternalApi.Plumber.{PipelineService, ValidateYamlRequest}
  alias Plumber.Proto

  @start "version: v1.0\nname: A\nagent: {machine: {type: e1-standard-2, os_image: ubuntu2404}}\n"

  @syntax [
    {"a: b: c",
     ~S|{{:throw, {:yamerl_exception, [{:yamerl_parsing_error, :error, | <>
       ~S|'Block mapping value not allowed here', 1, 5, :block_mapping_value_not_allowed, | <>
       ~S|:undefined, []}]}}, "a: b: c"}|},
    {"a: \"\t\nb",
     ~S|{{:throw, {:yamerl_exception, [{:yamerl_parsing_error, :error, | <>
       ~S|'Unexpected end-of-stream while parsing flow scalar', 2, 2, :unexpected_eos, | <>
       ~S|{:yamerl_scalar, 1, 4, {:yamerl_tag, 1, 4, {:non_specific, '!'}}, :flow, | <>
       ~S|:double_quoted, ' b'}, []}]}}, "a: \"\t\nb"}|},
    {"a: ]",
     ~S|{{:throw, {:yamerl_exception, [{:yamerl_parsing_error, :error, | <>
       ~S|'The sequence closing character doesn\'t match any opening character', 1, 4, | <>
       ~S|:closing_never_opened_flow_collection, :undefined, []}]}}, "a: ]"}|},
    {"a: !x b",
     ~S|{{:throw, {:yamerl_exception, [{:yamerl_parsing_error, :error, | <>
       ~S|'Tag "!x" unrecognized by any module', 1, 4, :unrecognized_node, | <>
       ~S|{:yamerl_tag, 1, 4, '!x'}, []}]}}, "a: !x b"}|},
    {"", ~s("Required property 'version' missing or not string")},
    {"text", ~s({:expected_map, "text"})},
    {"- 1", "{:expected_map, [1]}"},
    {"version: 1.0", ~s("Required property 'version' missing or not string")},
    {"version: v9.9", ~s("Version: 'v9.9' is not supported!")}
  ]

  @schema [
    {"", [{"Required property blocks was not present.", "#"}]},
    {"blocks: 1", [{"Type mismatch. Expected Array but got Integer.", "#/blocks"}]},
    {"blocks:\n  - task: 1\n    name: 2.5\nqueue: {name: 1}\nžć: 1",
     [
       {"Type mismatch. Expected String but got Number.", "#/blocks/0/name"},
       {"Type mismatch. Expected Object but got Integer.", "#/blocks/0/task"},
       {"Expected exactly one of the schemata to match, but none of them did.", "#/queue"},
       {"Schema does not allow additional properties.", "#/žć"}
     ]},
    {"blocks:\n  - task: {}",
     [{"Expected any of the schemata to match but none did.", "#/blocks/0/task"}]},
    {"blocks:\n  - task: {jobs: []}",
     [{"Expected a minimum of 1 items but got 0.", "#/blocks/0/task/jobs"}]},
    {"blocks:\n  - task: {jobs: [{commands: [a], commands_file: b}]}",
     [
       {"Expected exactly one of the schemata to match, but the schemata at the following " <>
          "indexes did: 0, 1.", "#/blocks/0/task/jobs/0"}
     ]},
    {"blocks:\n  - task: {env_vars: [{name: A}, {name: B, value: 1}], jobs: [{commands: [true, ~]}]}",
     [
       {"Required property value was not present.", "#/blocks/0/task/env_vars/0"},
       {"Type mismatch. Expected String but got Integer.", "#/blocks/0/task/env_vars/1/value"},
       {"Type mismatch. Expected String but got Boolean.", "#/blocks/0/task/jobs/0/commands/0"},
       {"Type mismatch. Expected String but got Null.", "#/blocks/0/task/jobs/0/commands/1"}
     ]},
    {"blocks:\n  - {skip: {when: true}, run: {when: true}, task: {jobs: [{commands: [a]}]}}",
     [{"Expected schema not to match but it did.", "#/blocks/0"}]},
    {"blocks:\n  - task: {jobs: [{commands: [a]}]}\nexecution_time_limit: {hours: 0}",
     [{"Expected the value to be >= 1", "#/execution_time_limit/hours"}]},
    {"blocks:\n  - task: {jobs: [{commands: [a]}]}\npromotions:\n  - name: P",
     [{"Required property pipeline_file was not present.", "#/promotions/0"}]}
  ]

  @blocks [
    {"blocks:\n  - {name: A, dependencies: [X], task: {jobs: [{commands: [a]}]}}",
     ~s({:unknown_block_name, "X"})},
    {"blocks:\n  - {name: A, dependencies: [B], task: {jobs: [{commands: [a]}]}}\n" <>
       "  - {name: B, dependencies: [A], task: {jobs: [{commands: [a]}]}}",
     ~s("Circular dependency between blocks detected: 'A' → 'B' → 'A'. ) <>
       ~s(Blocks cannot depend on each other in a cycle.")}
  ]

  setup do
    {:ok, channel} = Plumber.Grpc.Connection.connect("localhost:50053")
    {:ok, channel: channel}
  end

  test "files that can't be read", %{channel: channel} do
    for {file, text} <- @syntax do
      assert {file, validate(channel, file)} == {file, {1, "{:malformed, #{text}}"}}
    end
  end

  test "files that the schema doesn't allow", %{channel: channel} do
    for {rest, errors} <- @schema do
      list = Enum.map_join(errors, ", ", fn {text, path} -> ~s({"#{text}", "#{path}"}) end)
      assert {rest, validate(channel, @start <> rest)} == {rest, {1, "{:malformed, [#{list}]}"}}
    end

    assert validate(channel, "version: v1.0") ==
             {1, ~s({:malformed, [{"Required properties agent, blocks were not present.", "#"}]})}
  end

  test "wrong dependencies of blocks", %{channel: channel} do
    for {rest, text} <- @blocks do
      assert {rest, validate(channel, @start <> rest)} == {rest, {1, "{:malformed, #{text}}"}}
    end
  end

  test "a valid file", %{channel: channel} do
    file = @start <> "blocks:\n  - task: {jobs: [{commands: [make]}]}"
    assert validate(channel, file) == {0, "YAML definition is valid."}
  end

  defp validate(channel, file) do
    request = Proto.new(ValidateYamlRequest, yaml_definition: file)
    assert {:ok, response} = PipelineService.Stub.validate_yaml(channel, request)
    {response.response_status.code, response.response_status.message}
  end
end
