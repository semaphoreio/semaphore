import Config

#
# Database configuration
#

config :zebra, Zebra.LegacyRepo,
  adapter: Ecto.Adapters.Postgres,
  database: System.get_env("POSTGRES_DB_NAME") || "front",
  username: System.get_env("POSTGRES_DB_USER") || "postgres",
  password: System.get_env("POSTGRES_DB_PASSWORD") || "the-cake-is-a-lie",
  hostname: System.get_env("POSTGRES_DB_HOST") || "0.0.0.0",
  pool_size: String.to_integer(System.get_env("POSTGRES_DB_POOL_SIZE") || "1"),
  parameters: [application_name: "zebra"],
  # false, or the options of an encrypted connection that doesn't check the certificate
  ssl: System.get_env("POSTGRES_DB_SSL") == "true" && [verify: :verify_none],
  # Calls that wait for a free connection give up after as long as before
  queue_interval: 1_000

#
# Custom modules configuration
#

config :zebra, Zebra.Workers.JobRequestFactory,
  broker_url: System.get_env("JOB_CALLBACK_BROKER_URL") || "s2-callback.semaphoretest.xyz",
  timeout: 1_000,
  # Parsed, validated and defaulted by JobRequestFactory.Settings at boot.
  parallelism: System.get_env("JOB_REQUEST_FACTORY_PARALLELISM"),
  records_per_tick: System.get_env("JOB_REQUEST_FACTORY_RECORDS_PER_TICK"),
  process_timeout: System.get_env("JOB_REQUEST_FACTORY_PROCESS_TIMEOUT_MS")

config :zebra, Zebra.Workers.WaitingJobTerminator,
  max_scheduled_time_in_seconds: System.get_env("MAX_SCHEDULED_TIME_IN_SECONDS") || "86400"

config :zebra, Zebra.Workers.JobDeletionPolicyWorker,
  naptime: String.to_integer(System.get_env("JOB_DELETION_POLICY_WORKER_NAPTIME_MS") || "60000"),
  longnaptime: String.to_integer(System.get_env("JOB_DELETION_POLICY_WORKER_LONGNAPTIME_MS") || "600000"),
  batch_size: String.to_integer(System.get_env("JOB_DELETION_POLICY_WORKER_BATCH_SIZE") || "100")

# Defaults: 250 rows per tick, a tick per second while there is work, so at
# most ~21M rows a day; every 10 minutes once caught up with the cutoff.
config :zebra, Zebra.Workers.FinishedJobCleaner,
  cutoff_days: String.to_integer(System.get_env("FINISHED_JOB_CLEANER_CUTOFF_DAYS") || "3"),
  batch_size: String.to_integer(System.get_env("FINISHED_JOB_CLEANER_BATCH_SIZE") || "250"),
  naptime: String.to_integer(System.get_env("FINISHED_JOB_CLEANER_NAPTIME_MS") || "1000"),
  longnaptime: String.to_integer(System.get_env("FINISHED_JOB_CLEANER_LONGNAPTIME_MS") || "600000")

# Same throttling defaults as the cleaner. Every trimmed row rewrites its
# request, so set a lower batch size for the first pass on large tables.
config :zebra, Zebra.Workers.FinishedJobRequestTrimmer,
  cutoff_days: String.to_integer(System.get_env("FINISHED_JOB_REQUEST_TRIMMER_CUTOFF_DAYS") || "3"),
  batch_size: String.to_integer(System.get_env("FINISHED_JOB_REQUEST_TRIMMER_BATCH_SIZE") || "250"),
  naptime: String.to_integer(System.get_env("FINISHED_JOB_REQUEST_TRIMMER_NAPTIME_MS") || "1000"),
  longnaptime: String.to_integer(System.get_env("FINISHED_JOB_REQUEST_TRIMMER_LONGNAPTIME_MS") || "600000")

config :zebra, Zebra.Workers.JobDeletionPolicyMarker,
  grace_period_days: String.to_integer(System.get_env("JOB_DELETION_POLICY_MARKER_GRACE_PERIOD_DAYS") || "15"),
  batch_size: String.to_integer(System.get_env("JOB_DELETION_POLICY_MARKER_BATCH_SIZE") || "1000")

#
# Feature provider configuration
#

if config_env() == :prod do
  feature_provider =
    System.get_env("FEATURE_YAML_PATH")
    |> case do
      nil ->
        {Zebra.FeatureHubProvider,
          [
            cache: {FeatureProvider.CachexCache, name: :feature_provider_cache, ttl_ms: :timer.hours(6)}
          ]}
      path ->
        {FeatureProvider.YamlProvider, [yaml_path: path, agent_name: :feature_provider_agent]}
    end

  config :zebra, feature_provider: feature_provider
else
  config :zebra, feature_provider: {Support.MockedProvider, []}
end

#
# AMQP configuration
#

config :zebra, amqp_url: System.get_env("AMQP_URL") || "amqp://127.0.0.1:5672"

if System.get_env("AMQP_URL") != nil do
  config :amqp,
    connections: [
      amqp: [url: System.get_env("AMQP_URL"), name: "#{System.get_env("HOSTNAME", "zebra")}"]
    ],
    channels: [
      task_finisher: [connection: :amqp],
      job_finisher: [connection: :amqp],
      job_deletion: [connection: :amqp]
    ]
end

#
# statsd configuration
#

{metric_channel, metrics_format} =
  System.get_env("ON_PREM")
  |> case do
    "true" -> {:external, :aws_cloudwatch}
    _ -> {:internal, :statsd_graphite}
  end

config :watchman,
  host: System.get_env("METRICS_HOST") || "0.0.0.0",
  port: (System.get_env("METRICS_PORT") || "8125") |> Integer.parse() |> elem(0),
  send_only: metric_channel,
  external_backend: metrics_format,
  prefix:
    System.get_env("METRICS_PREFIX") || "zebra.#{System.get_env("METRICS_NAMESPACE") || "dev"}"

config :sentry,
  dsn: System.get_env("SENTRY_DSN"),
  filter: Zebra.SentryFilter,
  environment_name: config_env(),
  tags: %{
    application: "zebra"
  },
  included_environments: []

if config_env() == :prod do
  config :zebra, domain: System.get_env("BASE_DOMAIN")

  config :zebra, artifacthub_api_endpoint: System.fetch_env!("INTERNAL_API_URL_ARTIFACTHUB")
  config :zebra, cachehub_api_endpoint: System.fetch_env!("INTERNAL_API_URL_CACHEHUB")
  config :zebra, chmura_endpoint: System.fetch_env!("INTERNAL_API_URL_CHMURA")
  config :zebra, dt_api_endpoint: System.fetch_env!("INTERNAL_API_URL_GOFER")
  config :zebra, feature_api_endpoint: System.fetch_env!("INTERNAL_API_URL_FEATURE")
  config :zebra, loghub2_api_endpoint: System.fetch_env!("INTERNAL_API_URL_LOGHUB2")
  config :zebra, organization_api_endpoint: System.fetch_env!("INTERNAL_API_URL_ORGANIZATION")
  config :zebra, projecthub_api_endpoint: System.fetch_env!("INTERNAL_API_URL_PROJECT")
  config :zebra, rbac_endpoint: System.fetch_env!("INTERNAL_API_URL_RBAC")
  config :zebra, repo_proxy_api_endpoint: System.fetch_env!("INTERNAL_API_URL_REPO_PROXY")
  config :zebra, repository_api_endpoint: System.fetch_env!("INTERNAL_API_URL_REPOSITORY")
  config :zebra, secrethub_api_endpoint: System.fetch_env!("INTERNAL_API_URL_SECRETHUB") # sobelow_skip ["Config.Secrets"]
  config :zebra, self_hosted_agents_grpc_endpoint: System.fetch_env!("INTERNAL_API_URL_AGENTHUB")
end
