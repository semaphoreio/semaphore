defmodule Guard.Application do
  @moduledoc false

  use Application
  alias Guard.Grpc.{ErrorText, ExceptionLog, HealthCheck}
  alias Guard.Services

  require Logger

  @guard_env Application.compile_env!(:guard, :environment)

  # The server refuses requests of more than 4 MB by default
  @max_body_size 16 * 1024 * 1024

  def start(_type, _args) do
    Logger.info("Running application in #{@guard_env} environment")

    if start_fun_registry?(@guard_env) do
      {:ok, _} = FunRegistry.start()
    end

    # Disables too verbose logging from amqp supervisors
    :logger.add_primary_filter(
      :ignore_rabbitmq_progress_reports,
      {&:logger_filters.domain/2, {:stop, :equal, [:progress]}}
    )

    # The client writes two lines per call at the debug level
    Logger.put_application_level(:grpc, :info)
    ExceptionLog.attach()

    # What starts last stops first: the servers must not outlive what they need for an answer.
    services = [repo(Guard.Repo), repo(Guard.FrontRepo)] ++ start_instance_config() ++ caches()
    children = add_api_servers(services ++ init_feature_provider())

    if @guard_env == :prod, do: report_errors()

    opts = [strategy: :one_for_one, name: Guard.Supervisor, max_restarts: 1000]
    Supervisor.start_link(children, opts)
  end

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

  defp start_fun_registry?(env) when env in [:test, :dev], do: true
  defp start_fun_registry?(_env), do: false

  # The pool would close its connections one by one while the application stops. A message that is
  # processed at that time must not meet a closing pool: it stays unacknowledged and is delivered again.
  defp repo(module), do: Supervisor.child_spec({module, []}, shutdown: :brutal_kill)

  defp start_instance_config do
    if System.get_env("START_INSTANCE_CONFIG") == "true" do
      [repo(Guard.InstanceConfigRepo)]
    else
      []
    end
  end

  defp init_feature_provider do
    with {:start, "true"} <- {:start, System.get_env("START_FEATURE_PROVIDER")},
         feature_provider <- Application.fetch_env!(:guard, :feature_provider),
         :ok <- FeatureProvider.init(feature_provider),
         {:yaml_provider, true} <- {:yaml_provider, !is_nil(System.get_env("FEATURE_YAML_PATH"))} do
      [feature_provider]
    else
      {:start, _} ->
        []

      {:yaml_provider, false} ->
        [{Guard.Services.FeatureProviderInvalidatorWorker, []}]

      _ ->
        []
    end
  end

  defp add_api_servers(services) do
    grpc = System.get_env("GRPC_API") || "true"
    rabbit = System.get_env("RABBIT_CONSUMER") || "true"
    id = System.get_env("ID_API") || "false"
    instance_config_api = System.get_env("INSTANCE_CONFIG_API") || "false"

    services
    |> add_grpc_service(grpc)
    |> add_test_grpc_service(grpc, @guard_env)
    |> add_id_service(id)
    |> add_instance_config_api(instance_config_api)
    |> add_rabbit_workers(rabbit)
    |> add_scheduled_jobs()
  end

  defp add_scheduled_jobs(services) do
    organization_cleaner = System.get_env("START_ORGANIZATION_CLEANER") || "false"
    mcp_auth_code_cleaner = System.get_env("START_MCP_AUTH_CODE_CLEANER") || "false"
    cli_auth_code_cleaner = System.get_env("START_CLI_AUTH_CODE_CLEANER") || "false"
    owner_backfill = System.get_env("START_SERVICE_ACCOUNT_OWNER_BACKFILL") || "false"

    federated_identity_sync_drainer =
      System.get_env("START_FEDERATED_IDENTITY_SYNC_DRAINER") || "false"

    services
    |> add_organization_cleaner(organization_cleaner)
    |> add_mcp_auth_code_cleaner(mcp_auth_code_cleaner)
    |> add_cli_auth_code_cleaner(cli_auth_code_cleaner)
    |> add_federated_identity_sync_drainer(federated_identity_sync_drainer)
    |> add_owner_backfill(owner_backfill)
  end

  defp add_grpc_service(services, "true") do
    services ++
      [
        grpc_server(:grpc_supervisor, grpc_services(), 50_051)
      ]
  end

  defp add_grpc_service(services, _), do: services

  defp add_test_grpc_service(services, "true", :test) do
    services ++
      [
        grpc_server(:fake_grpc_supervisor, fake_grpc_services(), 50_052)
      ]
  end

  defp add_test_grpc_service(services, _, _), do: services

  defp grpc_server(id, services, port) do
    options = [
      servers: services,
      port: port,
      start_server: true,
      max_body_size: @max_body_size,
      adapter_opts: [
        max_concurrent_streams: :infinity,
        stream_handlers: [ErrorText, :grpc_stream_h]
      ],
      exception_log_filter: {ExceptionLog, :log_again?}
    ]

    Supervisor.child_spec({GRPC.Server.Supervisor, options}, id: id)
  end

  defp add_id_service(services, "true") do
    services ++
      [
        {Services.InstanceConfigInvalidatorWorker, []},
        Guard.CLIAuth.DeviceRateLimiter,
        web_server(Guard.Id.Api, 4003)
      ]
  end

  defp add_id_service(services, _), do: services

  defp add_instance_config_api(services, "true") do
    services ++
      [web_server(Guard.InstanceConfig.Api, 4004)]
  end

  defp add_instance_config_api(services, _), do: services

  # A socket reads 9216 bytes at once by default, and longer request lines and headers would pass.
  defp web_server(plug, port) do
    options = [port: port, transport_options: [socket_opts: [buffer: 1460]]]
    {Plug.Cowboy, scheme: :http, plug: plug, options: options}
  end

  defp add_rabbit_workers(services, "true") do
    services ++ rabbit_workers()
  end

  defp add_rabbit_workers(services, _), do: services

  defp add_organization_cleaner(services, "true") do
    services ++ organization_cleaner()
  end

  defp add_organization_cleaner(services, _), do: services

  defp add_mcp_auth_code_cleaner(services, "true") do
    services ++ [{Guard.McpOAuth.AuthCodeCleaner, []}]
  end

  defp add_mcp_auth_code_cleaner(services, _), do: services

  defp add_cli_auth_code_cleaner(services, "true") do
    services ++ [{Guard.CLIAuth.AuthCodeCleaner, []}]
  end

  defp add_cli_auth_code_cleaner(services, _), do: services

  defp add_federated_identity_sync_drainer(services, "true") do
    services ++ [{Guard.FederatedIdentitySyncDrainer, []}]
  end

  defp add_federated_identity_sync_drainer(services, _), do: services

  defp add_owner_backfill(services, "true") do
    services ++ [{Guard.ServiceAccount.OwnerBackfill, []}]
  end

  defp add_owner_backfill(services, _), do: services

  defp select_active(workers) do
    workers
    |> Enum.filter(fn %{worker: _w, active: active} -> active end)
    |> Enum.map(fn %{worker: worker, active: _a} -> worker end)
  end

  defp rabbit_workers do
    [
      {Services.OrganizationSuspended, []},
      {Services.OrganizationUnsuspended, []},
      {Services.OrganizationMachinesChanged, []}
    ]
  end

  defp organization_cleaner, do: [{Guard.OrganizationCleaner, []}]

  defp caches do
    select_active([
      %{
        worker: Supervisor.child_spec({Cachex, :ppl_cache}, id: :ppl_cache),
        active: true
      },
      %{
        worker:
          Supervisor.child_spec({Cachex, :feature_provider_cache}, id: :feature_provider_cache),
        active: true
      },
      %{
        worker: Supervisor.child_spec({Cachex, :config_cache}, id: :config_cache),
        active: true
      },
      %{
        worker:
          Supervisor.child_spec({Cachex, :oauth_refresh_failure_cache},
            id: :oauth_refresh_failure_cache
          ),
        active: true
      }
    ])
  end

  defp grpc_services do
    select_active([
      %{
        worker: HealthCheck,
        active: System.get_env("START_GPRC_HEALTH_CHECK") == "true"
      },
      %{
        worker: Guard.GrpcServers.Server,
        active: System.get_env("START_GPRC_GUARD_API") == "true"
      },
      %{
        worker: Guard.GrpcServers.AuthServer,
        active: System.get_env("START_GRPC_AUTH_API") == "true"
      },
      %{
        worker: Guard.GrpcServers.UserServer,
        active: System.get_env("START_GRPC_USER_API") == "true"
      },
      %{
        worker: Guard.GrpcServers.ServiceAccountServer,
        active: System.get_env("START_GRPC_SERVICE_ACCOUNT_API") == "true"
      },
      %{
        worker: Guard.GrpcServers.InstanceConfigServer,
        active: System.get_env("START_GRPC_INSTANCE_CONFIG_API") == "true"
      },
      %{
        worker: Guard.GrpcServers.OrganizationServer,
        active: System.get_env("START_GRPC_ORGANIZATION_API") == "true"
      }
    ])
  end

  defp fake_grpc_services do
    select_active([
      %{
        worker: Support.Fake.OrganizationService,
        active: @guard_env == :test
      },
      %{
        worker: Support.Fake.SecretService,
        active: @guard_env == :test
      },
      %{
        worker: Support.Fake.RepositoryService,
        active: @guard_env == :test
      },
      %{
        worker: Support.Fake.RbacService,
        active: @guard_env == :test
      },
      %{
        worker: Support.Fake.OktaService,
        active: @guard_env == :test
      }
    ])
  end
end
