defmodule GrpcHealthCheck.Server do
  @moduledoc false

  use GRPC.Server, service: Grpc.Health.V1.Health.Service

  def check(_request, _stream) do
    %Grpc.Health.V1.HealthCheckResponse{status: :SERVING}
  end
end
