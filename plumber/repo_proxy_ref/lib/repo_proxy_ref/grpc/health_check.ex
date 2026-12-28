defmodule RepoProxyRef.Grpc.HealthCheck do
  use GRPC.Server, service: Grpc.Health.V1.Health.Service, codecs: [Plumber.Grpc.Messages]

  alias Plumber.Proto
  alias Grpc.Health.V1.HealthCheckResponse

  def check(_req, _stream) do
    Proto.new(HealthCheckResponse, status: HealthCheckResponse.ServingStatus.value(:SERVING))
  end
end
