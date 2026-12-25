import Config

if System.get_env("TZDATA_DATA_DIRECTORY") != nil do
  config :tzdata, :data_dir, System.get_env("TZDATA_DATA_DIRECTORY")
else
  config :tzdata, :autoupdate, :disabled
end

config :repository_hub, amqp_url: System.get_env("AMQP_URL") || "amqp://127.0.0.1:5672"

if config_env() == :prod do
  config :watchman,
    prefix: "repository_hub.#{System.get_env("METRICS_NAMESPACE") || "dev"}"

  config :repository_hub, RepositoryHub.Repo,
    database: System.get_env("POSTGRES_DB_NAME"),
    username: System.get_env("POSTGRES_DB_USER"),
    password: System.get_env("POSTGRES_DB_PASSWORD"),
    hostname: System.get_env("POSTGRES_DB_HOST"),
    parameters: [application_name: "repository-hub"],
    pool_size: String.to_integer(System.get_env("POSTGRES_DB_POOL_SIZE") || "1"),
    # false, or the options of an encrypted connection that doesn't check the certificate
    ssl: System.get_env("POSTGRES_DB_SSL") == "true" && [verify: :verify_none]

  config :repository_hub,
    projecthub_grpc_server: System.get_env("PROJECTHUB_GRPC_URL"),
    user_grpc_server: System.get_env("USER_GRPC_URL"),
    repository_integrator_grpc_server: System.get_env("REPOSITORY_INTEGRATOR_GRPC_URL"),
    organization_grpc_endpoint: System.get_env("ORGANIZATION_GRPC_URL"),
    webhook_host: System.get_env("HOOKS_HOST") || "example.com/hooks",
    feature_grpc_endpoint: System.fetch_env!("INTERNAL_API_URL_FEATURE"),
    instance_config_grpc_endpoint: System.get_env("INTERNAL_API_URL_INSTANCE_CONFIG"),
    github_application_id: System.get_env("GITHUB_APPLICATION_ID")

  log_level =
    System.get_env("LOG_LEVEL", "info")
    |> String.downcase()
    |> String.trim()
    |> case do
      "debug" -> :debug
      "warning" -> :warning
      _ -> :info
    end

  config :logger,
    level: log_level

  config :sentry,
    dsn: System.get_env("SENTRY_DSN"),
    environment_name: System.get_env("SENTRY_ENV") || "development"

  config :repository_hub, RepositoryHub.DeployKeyEncryptor,
    module: {RepositoryHub.GRPCEncryptor, url: System.get_env("ENCRYPTOR_URL")}

  config :repository_hub, RepositoryHub.WebhookSecretEncryptor,
    module: {RepositoryHub.GRPCEncryptor, url: System.get_env("ENCRYPTOR_URL")}

  config :repository_hub, RepositoryHub.RemoteIdSyncWorker,
    enabled: System.get_env("REMOTE_ID_SYNC_ENABLED") != "false",
    rate_limit_per_minute: String.to_integer(System.get_env("REMOTE_ID_SYNC_RATE_LIMIT_PER_MINUTE") || "10")

  config :repository_hub, RepositoryHub.BuildStatusGuardCleanupWorker,
    enabled: System.get_env("BUILD_STATUS_GUARD_CLEANUP_ENABLED") != "false"

  feature_provider =
    case System.get_env("FEATURE_YAML_PATH") do
      nil ->
        {RepositoryHub.FeatureHubProvider,
         [
           # stale_ttl_ms keeps serving the last known flags while FeatureHub
           # is down, instead of reading the flag as off. A few hours rides out
           # an outage without keeping a day of orgs in ETS per pod. The breaker
           # stops calling FeatureHub while it is unreachable, so a lookup
           # doesn't wait for the gRPC timeout on every cache miss.
           cache:
             {FeatureProvider.CachexCache,
              name: :feature_provider_cache,
              ttl_ms: :timer.minutes(10),
              stale_ttl_ms: :timer.hours(4),
              breaker: :feature_provider_breaker}
         ]}

      path ->
        {FeatureProvider.YamlProvider, [yaml_path: path, agent_name: :feature_provider_agent]}
    end

  config FeatureProvider, :provider, feature_provider

  # A service account's projects take their owner's access to the repository. Off until
  # the accounts already there have owners, since without one they cannot add projects.
  config :repository_hub,
         :enforce_service_account_owner?,
         System.get_env("ENFORCE_SERVICE_ACCOUNT_OWNER") == "true"
end

on_prem? = if(System.get_env("ON_PREM") == "true", do: true, else: false)
config :repository_hub, :on_prem?, on_prem?
