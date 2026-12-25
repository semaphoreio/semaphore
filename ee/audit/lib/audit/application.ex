defmodule Audit.Application do
  @moduledoc false

  use Application

  alias Audit.Grpc.{ErrorText, ExceptionLog}

  @grpc_port 50_051

  # The gRPC server refuses requests of more than 4 MB by default
  @max_body_size 16 * 1024 * 1024

  def start(_type, _args) do
    provider = Application.fetch_env!(:audit, :feature_provider)
    FeatureProvider.init(provider)

    :logger.add_primary_filter(
      :ignore_rabbitmq_progress_reports,
      {&:logger_filters.domain/2, {:stop, :equal, [:progress]}}
    )

    env = Application.get_env(:audit, :environment)

    quiet_libraries()
    ExceptionLog.attach()

    grpc_options = [
      servers: grpc_services(env),
      port: @grpc_port,
      start_server: true,
      max_body_size: @max_body_size,
      adapter_opts: [stream_handlers: [ErrorText, :grpc_stream_h]],
      exception_log_filter: {ExceptionLog, :log_again?}
    ]

    children = [
      {repo(), true},
      {Supervisor.child_spec({Cachex, :feature_provider_cache}, id: :feature_provider_cache),
       true},
      {provider, System.get_env("FEATURE_YAML_PATH") != nil},
      {{Audit.Consumer, []}, enabled?("START_CONSUMER")},
      {{GRPC.Server.Supervisor, grpc_options}, enabled?("START_GRPC_API")},
      {{Audit.Streamer.Scheduler, []}, enabled?("START_STREAMER")},
      {{Audit.FeatureProviderInvalidatorWorker, []}, true}
    ]

    children = filter_enabled_children(children)

    opts = [strategy: :one_for_one, name: Audit.Supervisor, max_restarts: 1000]
    Supervisor.start_link(children, opts)
  end

  # The pool would close its connections one by one, after the cache has stopped. A message still in
  # progress would then find no cache and be confirmed without being stored.
  defp repo, do: Supervisor.child_spec({Audit.Repo, []}, shutdown: :brutal_kill)

  defp grpc_services(:test),
    do: [
      Audit.Api
    ]

  defp grpc_services(:dev), do: grpc_services(:test)
  defp grpc_services(:prod), do: [Audit.Grpc.HealthCheck, Audit.Api]

  defp filter_enabled_children(children) do
    children
    |> Enum.filter(fn {_child, enabled} -> enabled end)
    |> Enum.map(fn {child, _} -> child end)
  end

  # They write lines for each connection and call. A connection that fails is an error of the
  # call, and logged there.
  defp quiet_libraries do
    Logger.put_application_level(:grpc, :info)
    Logger.put_module_level(GRPC.Client.Adapters.Mint.ConnectionProcess, :none)
  end

  defp enabled?(env_var), do: System.get_env(env_var) == "true" && !IEx.started?()
end
