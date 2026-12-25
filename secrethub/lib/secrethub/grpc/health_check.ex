defmodule Secrethub.Grpc.HealthCheck do
  @moduledoc "Answers the probes of the API."
  use GRPC.Server, service: Grpc.Health.V1.Health.Service

  alias Grpc.Health.V1.HealthCheckResponse

  def check(_request, _stream), do: %HealthCheckResponse{status: :SERVING}
end
