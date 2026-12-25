defmodule Test.MockPlumberService do
  use GRPC.Server, service: InternalApi.Plumber.PipelineService.Service

  alias Google.Protobuf.Timestamp
  alias InternalApi.Plumber.ResponseStatus.ResponseCode
  alias InternalApi.Plumber.Pipeline.{State, Result, ResultReason}

  alias InternalApi.Plumber.{
    ResponseStatus,
    ScheduleExtensionResponse,
    DescribeResponse,
    Pipeline
  }

  def describe(_request, _stream) do
    response_type = Application.get_env(:gofer, :test_plumber_service_describe_response)
    describe_response(response_type)
  end

  defp describe_response("running") do
    %DescribeResponse{
      response_status: %ResponseStatus{code: ResponseCode.value(:OK), message: ""},
      pipeline: %Pipeline{state: st_code("running"), result: code("passed")}
    }
  end

  defp describe_response("passed") do
    now = DateTime.utc_now() |> DateTime.to_unix()

    %DescribeResponse{
      response_status: %ResponseStatus{code: ResponseCode.value(:OK), message: ""},
      pipeline: %Pipeline{
        state: st_code("done"),
        result: code("passed"),
        done_at: %Timestamp{seconds: now}
      }
    }
  end

  defp describe_response("failed") do
    now = DateTime.utc_now() |> DateTime.to_unix()

    %DescribeResponse{
      response_status: %ResponseStatus{code: :OK, message: ""},
      pipeline: %Pipeline{
        state: st_code("done"),
        result: code("failed"),
        done_at: %Timestamp{seconds: now},
        result_reason: rr_code("test")
      }
    }
  end

  defp describe_response("bad_param") do
    %DescribeResponse{response_status: %ResponseStatus{code: :BAD_PARAM, message: "Error"}}
  end

  defp describe_response("limit_exceeded") do
    %DescribeResponse{
      response_status: %ResponseStatus{
        code: ResponseCode.value(:LIMIT_EXCEEDED),
        message: "Error"
      }
    }
  end

  defp describe_response("timeout") do
    :timer.sleep(5_000)
    %DescribeResponse{}
  end

  defp st_code(result) do
    result |> String.upcase() |> String.to_atom() |> State.value()
  end

  defp code(result) do
    result |> String.upcase() |> String.to_atom() |> Result.value()
  end

  defp rr_code(result) do
    result |> String.upcase() |> String.to_atom() |> ResultReason.value()
  end

  def schedule_extension(_request, _stream) do
    response_type = Application.get_env(:gofer, :test_plumber_service_schedule_response)
    schedule_response(response_type)
  end

  defp schedule_response("valid") do
    %ScheduleExtensionResponse{
      response_status: %ResponseStatus{code: ResponseCode.value(:OK), message: ""},
      ppl_id: UUID.uuid4()
    }
  end

  defp schedule_response("bad_param") do
    %ScheduleExtensionResponse{
      response_status: %ResponseStatus{code: ResponseCode.value(:BAD_PARAM), message: "Error"},
      ppl_id: ""
    }
  end

  defp schedule_response("timeout") do
    :timer.sleep(5_000)
    %ScheduleExtensionResponse{}
  end
end
