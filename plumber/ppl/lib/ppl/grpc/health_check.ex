defmodule Ppl.Grpc.HealthCheck do
  @moduledoc """
  Serves as an backend for a go client used for liveness probing on kubernetes.
  """

  alias Plumber.Grpc.Connection
  alias Plumber.Proto
  alias Grpc.Health.V1
  alias V1.Health.Service, as: HealthService
  alias V1.HealthCheckResponse
  alias HealthCheckResponse.ServingStatus
  alias InternalApi.Plumber.{VersionRequest, PipelineService}

  use GRPC.Server, service: HealthService, codecs: [Plumber.Grpc.Messages]

  def check(_request, _) do
    {:ok, channel} = Connection.connect("localhost:50053")
    request = Proto.new(VersionRequest)

    {:ok, _response} =
      PipelineService.Stub.version(channel, request)

    Proto.new(HealthCheckResponse, status: ServingStatus.value(:SERVING))
  end
end
