defmodule PreFlightChecks.GRPC do
  @moduledoc """
  gRPC server supervisor definition
  """

  def child_spec([]) do
    %{
      id: PreFlightChecks.GRPC,
      start: {
        GRPC.Server.Supervisor,
        :start_link,
        [options()]
      }
    }
  end

  # The library accepts 4 MiB by default, which is less than a definition may have.
  @max_body_size 16 * 1024 * 1024

  defp options do
    [
      servers: [PreFlightChecks.GRPC.Server, PreFlightChecks.GRPC.HealthCheck],
      port: 50_051,
      max_body_size: @max_body_size,
      start_server: true
    ]
  end
end
