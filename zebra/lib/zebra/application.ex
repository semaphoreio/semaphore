defmodule Zebra.Application do
  use Application

  require Logger

  @grpc_port 50_051

  # The server refuses requests of more than 4 MB by default
  @max_body_size 16 * 1024 * 1024

  alias Zebra.Grpc.{ErrorText, ExceptionLog}
  alias Zebra.Workers

  def start(_type, _args) do
    {:ok, _} = LoggerBackends.add(Sentry.LoggerBackend)

    # The reports of errors are the only reason for this backend
    :ok =
      :logger.add_handler_filter(
        LoggerBackends,
        :only_errors,
        {&:logger_filters.level/2, {:stop, :lt, :error}}
      )

    # The gRPC client writes debug lines for every call, also for the ones that succeed
    Logger.put_application_level(:grpc, :info)

    # One failed call would write an error for each of its attempts to connect
    Logger.put_module_level(GRPC.Client.Adapters.Mint.ConnectionProcess, :none)

    ExceptionLog.attach()

    provider = Application.fetch_env!(:zebra, :feature_provider)
    FeatureProvider.init(provider)

    #
    # Amqp is logging like a madman. To disable unnecessary logs,
    # we followed https://github.com/pma/amqp/issues/110#issuecomment-442761299.
    #
    :logger.add_primary_filter(
      :ignore_rabbitmq_progress_reports,
      {&:logger_filters.domain/2, {:stop, :equal, [:progress]}}
    )

    grpc_services =
      fake_services(Application.get_env(:zebra, :environment)) ++
        filter_enabled([
          {Zebra.Apis.PublicJobApi, enabled?("START_PUBLIC_JOB_API")},
          {Zebra.Apis.InternalJobApi, enabled?("START_INTERNAL_JOB_API")},
          {Zebra.Apis.InternalTaskApi, enabled?("START_INTERNAL_TASK_API")},
          {Zebra.Grpc.HealthCheck, enabled?("START_GRPC_HEALTH_CHECK")}
        ])

    grpc_enabled = grpc_services != [] && !IEx.started?()

    grpc_options = [
      servers: grpc_services,
      port: @grpc_port,
      start_server: true,
      max_body_size: @max_body_size,
      adapter_opts: [
        stream_handlers: [ErrorText, :grpc_stream_h],
        max_concurrent_streams: :infinity,
        # Each acceptor has its own group of connections, and a stop closes the groups one by one
        num_acceptors: 1
      ],
      exception_log_filter: {ExceptionLog, :log_again?}
    ]

    children =
      filter_enabled([
        {repo(), true},
        {provider, System.get_env("FEATURE_YAML_PATH") != nil},
        {Supervisor.child_spec({Cachex, :zebra_cache}, id: :zebra_cache), true},
        {Supervisor.child_spec({Cachex, :feature_provider_cache}, id: :feature_provider_cache),
         true},
        # Last, so that the first calls find everything they need
        {{GRPC.Server.Supervisor, grpc_options}, grpc_enabled}
      ])

    workers =
      Workers.active()
      |> Enum.map(fn w ->
        %{
          id: w,
          start: {w, :start_link, []}
        }
      end)

    children = children ++ workers

    Enum.each(children, fn c ->
      Logger.info("Starting: #{inspect(c)}")
    end)

    opts = [strategy: :one_for_one, name: Zebra.Supervisor, max_restarts: 1000]
    Supervisor.start_link(children, opts)
  end

  # The backend would report its own failures again and again while the application stops
  def prep_stop(state) do
    LoggerBackends.remove(Sentry.LoggerBackend)
    state
  end

  # The pool would close its connections one by one while the application stops. What still runs at
  # that time must not meet a closing pool.
  defp repo, do: Supervisor.child_spec({Zebra.LegacyRepo, []}, shutdown: :brutal_kill)

  def enabled?(env_var) do
    System.get_env(env_var) == "true" && !IEx.started?()
  end

  def filter_enabled(list) do
    list
    |> Enum.filter(fn e -> elem(e, 1) end)
    |> Enum.map(fn e -> elem(e, 0) end)
  end

  def fake_services(:test),
    do: [
      Support.FakeServers.RBAC,
      Support.FakeServers.ProjecthubApi,
      Support.FakeServers.Loghub2Api,
      Support.FakeServers.OrganizationApi,
      Support.FakeServers.SecretsApi,
      Support.FakeServers.ArtifactApi,
      Support.FakeServers.CacheApi,
      Support.FakeServers.RepoProxyApi,
      Support.FakeServers.ChmuraApi,
      Support.FakeServers.SelfHosted,
      Support.FakeServers.RepositoryApi,
      Support.FakeServers.DeploymentTargetsApi
    ]

  def fake_services(_), do: []
end
