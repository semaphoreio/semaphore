defmodule PipelinesAPI.Util.ProtoTest do
  use ExUnit.Case, async: true

  import Support.Messages, only: [build: 2]

  alias Google.Protobuf.Timestamp
  alias InternalApi.Gofer.DeploymentTargets.{CreateRequest, DeploymentTarget, SubjectRule}
  alias InternalApi.Plumber.{Block, Pipeline}
  alias InternalApi.Secrethub.Secret
  alias InternalApi.SelfHosted.ListRequest
  alias PipelinesAPI.Util.Proto

  describe "to_map" do
    test "gives the fields of a message and of the messages in it" do
      job = build(Block.Job, name: "Job", index: 2)
      block = build(Block, block_id: "b1", state: 3, result: 2, jobs: [job])

      assert {:ok, map} = Proto.to_map(block)
      assert %{block_id: "b1", state: :DONE, result: :CANCELED, jobs: [job]} = map
      assert job == %{name: "Job", index: 2, job_id: "", status: "", result: ""}
      refute Enum.any?(Map.keys(map), &(&1 |> Atom.to_string() |> String.starts_with?("__")))
    end

    test "takes an enum value as a number and as a name" do
      for value <- [1, :PENDING],
          do: assert(Proto.to_map!(%Pipeline{state: value}).state == :PENDING)
    end

    test "fails for an enum value without a name" do
      assert {:error, %ArgumentError{}} = Proto.to_map(build(Block, state: 99))
    end

    test "fails for what is not a message" do
      for value <- [%{}, nil, "text"], do: assert({:error, _} = Proto.to_map(value))
    end

    test "uses a transformation for messages and enums, with the name of the field" do
      pipeline = build(Pipeline, state: 1, created_at: build(Timestamp, seconds: 5))

      transformations = %{
        Timestamp => {__MODULE__, :describe_field},
        Pipeline.State => fn name, value -> {name, value} end
      }

      map = Proto.to_map!(pipeline, transformations: transformations)
      assert map.created_at == "created_at: 5"
      assert map.state == {:state, 1}
      assert map.done_at == nil
    end
  end

  def describe_field(name, timestamp), do: "#{name}: #{timestamp.seconds}"

  describe "deep_new" do
    test "builds the messages in a message" do
      attrs = %{target: %{name: "t", subject_rules: [%{type: :ROLE, subject_id: "r"}]}}

      assert {:ok, request} = Proto.deep_new(attrs, CreateRequest)
      assert %CreateRequest{target: %DeploymentTarget{name: "t", url: ""} = target} = request
      assert [%SubjectRule{type: 1, subject_id: "r"}] = target.subject_rules
      assert CreateRequest.encode(request) |> CreateRequest.decode() |> Map.get(:target)
    end

    test "takes the module first as well, and attributes as a keyword list" do
      assert Proto.deep_new!(ListRequest, page: 2) == Proto.deep_new!(%{page: 2}, ListRequest)
    end

    test "ignores keys that are not a field" do
      assert Proto.deep_new!(%{:nope => 1, "page" => 3}, ListRequest) == build(ListRequest, [])
    end

    test "takes text keys only when asked to, and ignores unknown ones" do
      attrs = %{"env_vars" => [%{"name" => "A", "value" => "1"}], "unknown" => 1}

      assert Proto.deep_new!(attrs, Secret.Data).env_vars == []

      assert [%Secret.EnvVar{name: "A", value: "1"}] =
               Proto.deep_new!(attrs, Secret.Data, string_keys_to_atoms: true).env_vars
    end

    test "a list that is nil is empty" do
      assert Proto.deep_new!(%{env_vars: nil}, Secret.Data).env_vars == []
    end

    test "says which value has the wrong type" do
      for {attrs, module, message} <- [
            {%{page: "1"}, ListRequest, ~s(Field: 'page': Expected :int32 argument, got '"1"')},
            {%{organization_id: 1}, ListRequest,
             "Field: 'organization_id': Expected string argument, got '1'"},
            {%{type: :NOPE}, SubjectRule, "Field 'type': not valid enum key: 'NOPE'"},
            {%{terminate_request: nil}, Pipeline,
             "Field: 'terminate_request': Expected string argument, got 'nil'"},
            {%{with_after_task: "yes"}, Pipeline,
             ~s(Field: 'with_after_task': Expected boolean argument, got '"yes"')}
          ] do
        assert {:error, %RuntimeError{message: ^message}} = Proto.deep_new(attrs, module)
      end
    end

    test "fails for a message without a value" do
      assert {:error, _} = Proto.deep_new(%{target: nil}, CreateRequest)
      assert {:error, _} = Proto.deep_new(%{target: "text"}, CreateRequest)
    end
  end
end
