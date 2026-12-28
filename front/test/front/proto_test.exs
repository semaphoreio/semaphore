defmodule Front.ProtoTest do
  use ExUnit.Case, async: true

  alias Front.Proto
  alias Google.Protobuf.Timestamp
  alias InternalApi.Gofer.DeploymentTargets.{CreateRequest, DeploymentTarget, SubjectRule}
  alias InternalApi.Plumber.{Block, Pipeline}
  alias InternalApi.Secrethub.Secret
  alias InternalApi.SelfHosted.ListRequest

  describe "enum_key" do
    test "takes a number and a name" do
      assert for(value <- [0, 5, :DONE], do: Proto.enum_key(value, Pipeline.State)) ==
               [:INITIALIZING, :DONE, :DONE]
    end

    test "fails for what the enum doesn't have" do
      for value <- [99, -1, nil, :NOPE, "DONE"],
          do: assert_raise(ArgumentError, fn -> Proto.enum_key(value, Pipeline.State) end)
    end
  end

  describe "to_map" do
    test "gives the fields of a message and of the messages in it" do
      job = %Block.Job{name: "Job", index: 2}
      block = %Block{block_id: "b1", state: 3, result: 2, jobs: [job]}

      assert {:ok, map} = Proto.to_map(block)
      assert %{block_id: "b1", state: :DONE, result: :CANCELED, jobs: [job]} = map
      assert job == %{name: "Job", index: 2, job_id: "", status: "", result: ""}
      refute Enum.any?(Map.keys(map), &(&1 |> Atom.to_string() |> String.starts_with?("__")))
    end

    test "fails for an enum value without a name" do
      assert {:error, %ArgumentError{}} = Proto.to_map(%Block{state: 99})
    end

    test "fails for what is not a message" do
      for value <- [%{}, nil, "text"], do: assert({:error, _} = Proto.to_map(value))
    end

    test "uses a transformation for messages and enums, with the name of the field" do
      pipeline = %Pipeline{state: 1, created_at: %Timestamp{seconds: 5}}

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
    end

    test "takes the module first as well, and attributes as a keyword list" do
      assert Proto.deep_new!(ListRequest, page: 2) == Proto.deep_new!(%{page: 2}, ListRequest)
    end

    test "ignores keys that are not a field, and text keys" do
      assert Proto.deep_new!(%{:nope => 1, "page" => 3}, ListRequest) == %ListRequest{}
    end

    test "takes an enum value as a number, a name or a text" do
      for value <- [1, :ROLE, "ROLE"],
          do: assert(Proto.deep_new!(%{type: value}, SubjectRule).type == 1)
    end

    test "nil is the default of the type" do
      attrs = %{terminate_request: nil, with_after_task: nil, partial_rerun_of: nil}
      assert %{terminate_request: "", with_after_task: false} = Proto.deep_new!(attrs, Pipeline)
      assert Proto.deep_new!(%{page: nil}, ListRequest).page == 0
      assert Proto.deep_new!(%{env_vars: nil}, Secret.Data).env_vars == []
    end

    test "says which value has the wrong type" do
      for {attrs, module, message} <- [
            {%{page: "1"}, ListRequest, ~s(Field: 'page': Expected :int32 argument, got '"1"')},
            {%{organization_id: 1}, ListRequest,
             "Field: 'organization_id': Expected string argument, got '1'"},
            {%{type: :NOPE}, SubjectRule, "Field 'type': not valid enum key: 'NOPE'"},
            {%{type: nil}, SubjectRule, "Field 'type': not valid enum key: ''"},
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
