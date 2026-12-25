defmodule Gofer.Grpc.MessageBuilderTest do
  use ExUnit.Case, async: true

  alias Gofer.Grpc.MessageBuilder
  alias Google.Protobuf.Timestamp
  alias InternalApi.Gofer.{DescribeResponse, ResponseStatus, TargetDescription, TriggerEvent}
  alias InternalApi.Plumber.ScheduleExtensionRequest

  test "messages in a message are built from maps, and unknown keys are ignored" do
    assert MessageBuilder.build!(DescribeResponse, %{
             response_status: %{code: :NOT_FOUND, message: "text"},
             targets: [%{name: "a", id: 1}, %{name: "b"}],
             inserted_at: "now"
           }) == %DescribeResponse{
             response_status: %ResponseStatus{code: 2, message: "text"},
             targets: [%TargetDescription{name: "a"}, %TargetDescription{name: "b"}]
           }
  end

  test "nil is the default of the field" do
    values = %{switch_id: nil, pipeline_done: nil, targets: nil, response_status: nil}

    assert MessageBuilder.build!(DescribeResponse, values) == %DescribeResponse{}

    assert %{page_size: 0} =
             MessageBuilder.build!(InternalApi.Gofer.ListTriggerEventsResponse, %{page_size: nil})
  end

  test "an enum is given as text, atom or number" do
    for passed <- ["FAILED", :FAILED, 1] do
      assert %{processing_result: 1} =
               MessageBuilder.build!(TriggerEvent, %{processing_result: passed})
    end

    assert {:error, %ArgumentError{}} =
             MessageBuilder.build(TriggerEvent, %{processing_result: "failed"})
  end

  test "a transformation gets the name of the field and the value, also when it is nil" do
    timestamps = %{
      Timestamp => fn name, value ->
        %{seconds: if(value, do: 5, else: 0), nanos: byte_size("#{name}")}
      end
    }

    assert MessageBuilder.build!(
             TriggerEvent,
             %{triggered_at: "now", scheduled_at: nil},
             timestamps
           ) ==
             %TriggerEvent{
               triggered_at: %Timestamp{seconds: 5, nanos: 12},
               scheduled_at: %Timestamp{seconds: 0, nanos: 12}
             }
  end

  test "a value of the wrong type is an error with the name of the field" do
    for wrong <- [
          %{ppl_id: 1},
          %{auto_promoted: "true"},
          %{env_variables: ["a"]},
          %{file_path: :a}
        ] do
      [{name, _value}] = Map.to_list(wrong)

      assert {:error, error} = MessageBuilder.build(ScheduleExtensionRequest, wrong)
      assert Exception.message(error) =~ "Field: '#{name}': Expected"
    end
  end
end
