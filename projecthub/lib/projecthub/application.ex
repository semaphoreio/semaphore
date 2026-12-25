defmodule Projecthub.Application do
  @moduledoc false

  require Logger
  use Application

  alias Projecthub.Util.GRPC.ExceptionLog

  # The server refuses requests of more than 4 MB by default
  @max_body_size 16 * 1024 * 1024

  def start(_type, _args) do
    env = Application.fetch_env!(:projecthub, :environment)
    port = Application.fetch_env!(:projecthub, :grpc_port)
    provider = Application.fetch_env!(:projecthub, :feature_provider)
    FeatureProvider.init(provider)

    Logger.info("Running application in #{env} environment")

    # The gRPC client writes debug lines for every call, also for the ones that succeed
    Logger.put_application_level(:grpc, :info)
    # It writes an error for each attempt to connect, and the RabbitMQ client a line for each event.
    # What fails in the end is logged by the caller.
    Logger.put_module_level(GRPC.Client.Adapters.Mint.ConnectionProcess, :none)
    Logger.put_module_level(Tackle.Exchange, :warning)

    # Disables too verbose logging from amqp supervisors
    :logger.add_primary_filter(
      :ignore_rabbitmq_progress_reports,
      {&:logger_filters.domain/2, {:stop, :equal, [:progress]}}
    )

    ExceptionLog.attach()

    start_server? = enabled?(:start_internal_api?)
    start_worker? = enabled?(:start_project_init_worker?)
    start_cleaner = enabled?(:start_project_cleaner?)

    children =
      [
        repo(),
        {Projecthub.Workers.AgentStore, [name: :feature_store]},
        {Task.Supervisor, [name: Projecthub.TaskSupervisor]},
        {Projecthub.FeatureProviderInvalidatorWorker, []},
        %{
          id: FeatureProvider.Cachex,
          start: {Cachex, :start_link, [:feature_provider_cache, []]}
        }
      ] ++
        filter_enabled([
          {provider, System.get_env("FEATURE_YAML_PATH") != nil},
          {{Support.MemoryDb, []}, env != :prod},
          {{Projecthub.Workers.ProjectInit, []}, start_worker?},
          {{GRPC.Server.Supervisor, server_options(port)}, start_server?},
          {{Projecthub.Workers.ProjectCleaner, []}, start_cleaner}
        ])

    Enum.each(children, fn c ->
      Logger.info("Starting: #{inspect(c)}")
    end)

    opts = [strategy: :one_for_one, name: Projecthub.Supervisor, max_restarts: 1000]

    if env == :prod, do: report_errors()

    Supervisor.start_link(children, opts)
  end

  # The backend reports errors only, and for each warning it would print a notice of its own.
  def report_errors do
    {:ok, _} = LoggerBackends.add(Sentry.LoggerBackend)
    only_errors = {&:logger_filters.level/2, {:stop, :lt, :error}}
    :ok = :logger.add_handler_filter(LoggerBackends, :only_errors, only_errors)
  end

  # A release that stops can't send reports any more. Each try fails, and its failure would be
  # reported too, again and again until the end.
  def prep_stop(state) do
    LoggerBackends.remove(Sentry.LoggerBackend)
    state
  end

  # The pool would close its connections one by one while the application stops. What still runs at
  # that time must not meet a closing pool.
  defp repo, do: Supervisor.child_spec({Projecthub.Repo, []}, shutdown: :brutal_kill)

  defp server_options(port) do
    [
      endpoint: Projecthub.Api.Endpoint,
      port: port,
      start_server: true,
      max_body_size: @max_body_size,
      adapter_opts: [max_concurrent_streams: :infinity],
      exception_log_filter: {ExceptionLog, :log_again?}
    ]
  end

  defp filter_enabled(list) do
    list
    |> Enum.filter(fn e -> elem(e, 1) end)
    |> Enum.map(fn e -> elem(e, 0) end)
  end

  defp enabled?(env_var) do
    # System.get_env(env_var) == "true" && !IEx.started?()
    Application.get_env(:projecthub, env_var) == "true" && !IEx.started?()
  end
end
