defmodule Gofer.Grpc do
  @moduledoc """
  gRPC server supervisor definition
  """

  use GRPC.Endpoint

  alias Gofer.Grpc.{ErrorText, ExceptionLog}

  run Gofer.Grpc.HealthCheck

  run Gofer.Grpc.Server

  run Gofer.Grpc.DeploymentTargets.Server,
    interceptors: [
      {Gofer.Grpc.Watchman, prefix: "Gofer.grpc.deployment-targets"}
    ]

  @port 50_055
  # The gRPC server refuses requests of more than 4 MB by default
  @max_body_size 16 * 1024 * 1024

  def child_spec([]) do
    options = [
      endpoint: __MODULE__,
      port: @port,
      start_server: true,
      max_body_size: @max_body_size,
      adapter_opts: [stream_handlers: [ErrorText, :grpc_stream_h]],
      exception_log_filter: {ExceptionLog, :log_again?}
    ]

    start_args = {GRPC.Server.Supervisor, :start_link, [options]}
    %{id: Gofer.Grpc, start: start_args, type: :supervisor, shutdown: :infinity}
  end
end
