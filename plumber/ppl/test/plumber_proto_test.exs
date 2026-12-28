defmodule Plumber.ProtoTest do
  use ExUnit.Case, async: true

  alias Plumber.Grpc.Messages
  alias Google.Protobuf.Timestamp
  alias InternalApi.Plumber.{DescribeResponse, Pipeline, QueueType, ResponseStatus}
  alias InternalApi.Projecthub.Project.Spec.Repository
  alias InternalApi.Task.Task
  alias Plumber.Proto

  describe "new" do
    test "takes the module and the values in both orders, as a map or a list" do
      for status <- [
            Proto.new(ResponseStatus, code: 1, message: "text"),
            Proto.new(ResponseStatus, %{code: 1, message: "text"}),
            Proto.new([code: 1, message: "text"], ResponseStatus),
            Proto.new(%{code: 1, message: "text"}, ResponseStatus)
          ] do
        assert %ResponseStatus{code: 1, message: "text"} = status
      end
    end

    test "has defaults for the rest, and numbers for enums" do
      assert %Pipeline{ppl_id: "", state: 0, created_at: nil, with_after_task: false} =
               Proto.new(Pipeline)

      assert %{triggerer: nil, queue: nil, env_vars: []} = Proto.new(Pipeline)
    end

    test "ignores what the message has no field for" do
      assert Proto.new(ResponseStatus, unknown: 1) == Proto.new(ResponseStatus)
    end
  end

  describe "deep_new" do
    test "builds the messages inside, and gives the numbers for names of enums" do
      values = %{
        response_status: %{code: :BAD_PARAM, message: "text"},
        pipeline: %{state: :DONE, result: 3, created_at: %{seconds: 1}},
        blocks: [%{name: "a", jobs: [%{index: 1, status: "s"}]}, %{state: :RUNNING}]
      }

      assert {:ok, response} = Proto.deep_new(DescribeResponse, values)
      assert Proto.deep_new(values, DescribeResponse) == {:ok, response}
      assert Proto.deep_new!(DescribeResponse, values) == response

      assert %ResponseStatus{code: 1, message: "text"} = response.response_status
      assert %Pipeline{state: 5, result: 3, created_at: %Timestamp{seconds: 1}} = response.pipeline
      assert [%{name: "a", state: 0, jobs: [%{index: 1}]}, %{state: 1}] = response.blocks
      assert response |> DescribeResponse.encode() |> Messages.decode(DescribeResponse) == response
    end

    test "reads text as keys only if it is told to" do
      values = %{"code" => 1, "message" => "text", "unknown" => 2}

      assert Proto.deep_new!(ResponseStatus, values) == Proto.new(ResponseStatus)

      assert Proto.deep_new!(ResponseStatus, values, string_keys_to_atoms: true) ==
               Proto.new(ResponseStatus, code: 1, message: "text")
    end

    test "calls the functions for types of messages and enums" do
      transformations = %{
        Timestamp => fn _name, time -> %{seconds: if(time, do: DateTime.to_unix(time), else: 1)} end,
        Pipeline.State => {__MODULE__, :upcase}
      }

      values = %{created_at: ~U[1970-01-01 00:00:07Z], done_at: nil, state: "running"}

      assert %{created_at: %Timestamp{seconds: 7}, done_at: %Timestamp{seconds: 1}, state: 3} =
               Proto.deep_new!(Pipeline, values, transformations: transformations)
    end

    test "names the field that has a wrong value" do
      for {module, values, message} <- [
            {ResponseStatus, %{message: 1}, "Field: 'message': Expected string argument, got '1'"},
            {ResponseStatus, %{message: nil},
             "Field: 'message': Expected string argument, got 'nil'"},
            {Task, %{jobs: [%{index: "1"}]}, "Field: 'index': Expected :int32 argument, got '\"1\"'"},
            {Pipeline, %{with_after_task: 1},
             "Field: 'with_after_task': Expected boolean argument, got '1'"},
            {ResponseStatus, %{code: :NONE}, "Field 'code': not valid enum key: 'NONE'"},
            {ResponseStatus, %{code: "OK"},
             "Field: 'code': Expected InternalApi.Plumber.ResponseStatus.ResponseCode argument, got '\"OK\"'"},
            {DescribeResponse, %{pipeline: "id"},
             "Field: 'pipeline': Expected InternalApi.Plumber.Pipeline argument, got '\"id\"'"}
          ] do
        assert {:error, %RuntimeError{message: ^message}} = Proto.deep_new(module, values)
      end
    end
  end

  describe "to_map" do
    test "gives names for the numbers of enums, also inside and in lists" do
      message =
        Proto.deep_new!(DescribeResponse, %{
          response_status: %{code: 1},
          pipeline: %{state: 5, created_at: %{seconds: 1}},
          blocks: [%{state: 1}]
        })

      for message <- [message, message |> DescribeResponse.encode() |> Messages.decode(DescribeResponse)] do
        assert {:ok, map} = Proto.to_map(message)
        assert map == Proto.to_map!(message)
        assert map.response_status == %{code: :BAD_PARAM, message: ""}
        assert %{state: :DONE, result: :PASSED, created_at: %{seconds: 1, nanos: 0}} = map.pipeline
        assert %{done_at: nil, triggerer: nil} = map.pipeline
        assert [%{state: :RUNNING, jobs: []}] = map.blocks
        refute Map.has_key?(map, :__struct__)
      end

      request =
        Proto.deep_new!(InternalApi.Plumber.ListQueuesRequest,
          queue_types: [:USER_GENERATED, :IMPLICIT]
        )

      assert request.queue_types == [QueueType.value(:USER_GENERATED), QueueType.value(:IMPLICIT)]
      assert %{queue_types: [:USER_GENERATED, :IMPLICIT]} = Proto.to_map!(request)
    end

    test "can have text as keys" do
      assert Proto.to_map!(Proto.new(ResponseStatus), string_keys: true) ==
               %{"code" => :OK, "message" => ""}
    end

    test "calls the functions for types of messages and enums" do
      transformations = %{
        Timestamp => fn :created_at, %Timestamp{seconds: seconds} -> seconds end,
        Pipeline.State => fn :state, number -> number * 2 end
      }

      message = Proto.deep_new!(Pipeline, %{created_at: %{seconds: 7}, state: 3})

      assert %{created_at: 7, state: 6} = Proto.to_map!(message, transformations: transformations)
    end

    test "only takes messages, and only values of enums that have a name" do
      assert {:error, %RuntimeError{message: "Not a valid Proto struct: %{a: 1}"}} =
               Proto.to_map(%{a: 1})

      assert {:error, _exception} = Proto.to_map(Proto.new(ResponseStatus, code: 99))
    end

    test "messages without a value stay nothing" do
      assert %{integration_type: :GITHUB_OAUTH_TOKEN, status: nil, run_on: []} =
               Proto.to_map!(Proto.new(Repository))
    end
  end

  test "to_stored_map has text as keys and numbers for enums, on all levels" do
    message = Proto.deep_new!(Pipeline, %{state: 3, created_at: %{seconds: 7}, env_vars: [%{name: "A"}]})

    assert %{
             "state" => 3,
             "created_at" => %{"seconds" => 7, "nanos" => 0} = timestamp,
             "done_at" => nil,
             "env_vars" => [%{"name" => "A", "value" => ""} = env_var],
             "with_after_task" => false
           } = Proto.to_stored_map(message)

    assert map_size(timestamp) == 2
    assert map_size(env_var) == 2
  end

  test "enum_name! only returns names" do
    assert Proto.enum_name!(Pipeline.State, 3) == :RUNNING
    assert_raise_any(fn -> Proto.enum_name!(Pipeline.State, 99) end)
  end

  defp assert_raise_any(function) do
    function.()
    flunk("nothing was raised")
  rescue
    error -> assert error.__struct__ in [ArgumentError, FunctionClauseError]
  end

  def upcase(:state, value), do: value |> String.upcase() |> String.to_atom()
end
