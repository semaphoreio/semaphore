defmodule Gofer.Grpc.HealthCheck do
  @moduledoc """
  Serves as an backend for a go client used for livness probing on kubernetes.
  """

  alias Grpc.Health.V1
  alias V1.Health.Service, as: HealthService
  alias V1.HealthCheckResponse
  alias Gofer.Grpc.Connection
  alias InternalApi.Gofer.{VersionRequest, Switch}

  use GRPC.Server, service: HealthService

  def check(_request, _) do
    request = %VersionRequest{}

    {:ok, _response} =
      Connection.with_channel("localhost:50055", &Switch.Stub.version(&1, request))

    %HealthCheckResponse{status: :SERVING}
  end
end
