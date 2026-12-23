defmodule PreFlightChecks.GRPC.HealthCheck do
  @moduledoc """
  Serves as an backend for a go client used for liveness probing on kubernetes.
  """

  alias Grpc.Health.V1.Health.Service, as: HealthService
  alias Grpc.Health.V1.HealthCheckResponse
  alias InternalApi.PreFlightChecksHub, as: API
  alias API.PreFlightChecksService, as: APIService
  alias GRPC.Client.Adapters.Mint

  use GRPC.Server, service: HealthService

  # A connection from `GRPC.Stub.connect/2` outlives a caller that is stopped. This one is
  # opened by the adapter itself, which links it to the caller.
  @channel %GRPC.Channel{adapter: Mint, scheme: "http", host: "localhost", port: 50_051}

  def check(_request, _) do
    request = %API.DescribeRequest{}

    with {:ok, channel} <- Mint.connect(@channel),
         {:ok, _response} <- grpc_send(channel, request) do
      %HealthCheckResponse{status: :SERVING}
    end
  end

  defp grpc_send(channel, request),
    do: APIService.Stub.describe(channel, request),
    after: Mint.disconnect(channel)
end
