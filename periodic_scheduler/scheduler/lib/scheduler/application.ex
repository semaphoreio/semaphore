defmodule Scheduler.Application do
  @moduledoc """
  The main OTP Application for the Scheduler service.
  Handles startup of all components including repositories, gRPC servers, and workers.
  """

  use Application

  alias Scheduler.Grpc.{Connection, ErrorText, ExceptionLog}

  # The gRPC server refuses requests of more than 4 MB by default
  @max_body_size 64 * 1024 * 1024

  def start(_type, _args) do
    Application.stop(:watchman)
    Application.ensure_all_started(:watchman)

    provider = Application.fetch_env!(:scheduler, :feature_provider)
    FeatureProvider.init(provider)

    # The gRPC libraries write debug lines for every call, also for the ones that succeed
    Logger.put_application_level(:grpc, :info)
    Logger.put_module_level(GRPC.Client.Adapters.Mint.ConnectionProcess, :none)
    ExceptionLog.attach()
    Connection.attach()

    opts = [strategy: :one_for_one, name: Scheduler.Supervisor, max_restarts: 1000]
    get_env() |> children() |> Supervisor.start_link(opts)
  end

  def children(:test) do
    [
      repo(Scheduler.PeriodicsRepo),
      repo(Scheduler.FrontRepo),
      {GRPC.Server.Supervisor, grpc_options()},
      Scheduler.Workers.ScheduleTaskManager,
      Supervisor.child_spec(
        {Cachex, name: :feature_provider_cache},
        id: :feature_provider_cache
      )
    ] ++ feature_provider()
  end

  def children(_), do: Enum.concat(children(:test), children_())

  def children_() do
    [
      Scheduler.Workers.QuantumScheduler,
      Scheduler.Workers.Initializer,
      {Scheduler.EventsConsumers.OrgBlocked, []},
      {Scheduler.EventsConsumers.OrgUnblocked, []}
    ]
  end

  # The pool would close its connections one by one while the application stops. An event that is
  # handled at that time must not meet a closing pool: it stays unconfirmed and comes again.
  defp repo(module), do: Supervisor.child_spec({module, []}, shutdown: :brutal_kill)

  defp grpc_options do
    [
      servers: [Scheduler.Grpc.Server, Scheduler.Grpc.HealthCheck.Server],
      port: Application.get_env(:scheduler, :grpc_port, 50_050),
      start_server: true,
      max_body_size: @max_body_size,
      adapter_opts: [stream_handlers: [ErrorText, :grpc_stream_h]],
      exception_log_filter: {ExceptionLog, :log_again?}
    ]
  end

  def feature_provider do
    if System.get_env("FEATURE_YAML_PATH") != nil do
      [
        Application.fetch_env!(:scheduler, :feature_provider)
      ]
    else
      []
    end
  end

  defp get_env(), do: Application.get_env(:scheduler, :mix_env)
end
