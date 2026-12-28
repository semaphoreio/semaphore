defmodule TaskApiReferent.Grpc.HealthCheck do
  @moduledoc """
  Serves as an backend for a go client used for liveness probing on kubernetes.
  """

  alias Plumber.Grpc.Connection
  alias Plumber.Proto
  alias Grpc.Health.V1
  alias V1.Health.Service, as: HealthService
  alias V1.HealthCheckResponse
  alias HealthCheckResponse.ServingStatus
  alias InternalApi.Task.{DescribeRequest, TaskService}

  use GRPC.Server, service: HealthService, codecs: [Plumber.Grpc.Messages]

  def check(_request, _) do
    {:ok, channel} = Connection.connect("localhost:50051")
    request = Proto.new(DescribeRequest, task_id: "00000000-abcd-bcde-cdef-000000000000")
    status = GRPC.Status.not_found

    {:error, %GRPC.RPCError{status: ^status}} =
      channel
      |> TaskService.Stub.describe(request)

    Proto.new(HealthCheckResponse, status: ServingStatus.value(:SERVING))
  end
end
