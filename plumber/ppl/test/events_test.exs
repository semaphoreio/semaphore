defmodule Ppl.EventsTest do
  @moduledoc """
  The events that tell other services about new states.
  """
  use ExUnit.Case, async: true

  alias Plumber.Grpc.Messages
  alias InternalApi.Plumber.{AfterPipelineEvent, PipelineBlockEvent, PipelineEvent}

  @timestamp ~U[2023-11-14 22:13:20.123456Z]
  # field 3 or 2, seconds 1_700_000_000 and nanos 123_456_000
  @encoded_timestamp <<11, 8, 128, 226, 207, 170, 6, 16, 128, 148, 239, 58>>

  test "pipelines" do
    for {state, number} <- [
          {"initializing", 0},
          {"pending", 1},
          {"queuing", 2},
          {"running", 3},
          {"stopping", 4},
          {"done", 5}
        ] do
      params = %{pipeline_id: "id", state: state, timestamp: @timestamp}
      assert {:ok, event, exchange} = Ppl.Ppls.STMHandler.Common.publisher_callback(params)

      assert event == <<10, 2, "id">> <> enum(16, number) <> <<26>> <> @encoded_timestamp
      assert %{exchange: "pipeline_state_exchange", routing_key: ^state} = exchange
      assert %{pipeline_id: "id", state: ^number} = Messages.decode(event, PipelineEvent)
    end
  end

  test "blocks" do
    for {state, number} <- [
          {"waiting", 0},
          {"running", 1},
          {"stopping", 2},
          {"done", 3},
          {"initializing", 4}
        ] do
      params = %{pipeline_id: "id", block_id: "b", state: state, timestamp: @timestamp}
      assert {:ok, event, exchange} = Ppl.PplBlocks.STMHandler.Common.publisher_callback(params)

      assert event ==
               <<10, 2, "id", 18, 1, "b">> <> enum(24, number) <> <<34>> <> @encoded_timestamp

      assert %{exchange: "pipeline_block_state_exchange", routing_key: ^state} = exchange
      assert %{block_id: "b", state: ^number} = Messages.decode(event, PipelineBlockEvent)
    end
  end

  test "tasks after a pipeline" do
    for {state, number} <- [{"waiting", 0}, {"pending", 1}, {"running", 2}, {"done", 3}] do
      params = %{pipeline_id: "id", state: state, timestamp: @timestamp}
      assert {:ok, event, exchange} = Ppl.AfterPplTasks.STMHandler.Common.publisher_callback(params)

      assert event == <<10, 2, "id">> <> enum(16, number) <> <<26>> <> @encoded_timestamp
      assert %{exchange: "after_pipeline_state_exchange", routing_key: ^state} = exchange
      assert %{pipeline_id: "id", state: ^number} = Messages.decode(event, AfterPipelineEvent)
    end
  end

  # The first value of an enum isn't sent
  defp enum(_tag, 0), do: ""
  defp enum(tag, number), do: <<tag, number>>
end
