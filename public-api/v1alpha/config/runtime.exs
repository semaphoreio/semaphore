import Config

config :logger, level: (System.get_env("LOG_LEVEL") || "info") |> String.to_atom()

# Do not print empty line between log events.
config :logger, :console, format: "$time $metadata[$level] $levelpad$message\n"

config :pipelines_api,
       :feature_api_endpoint,
       System.get_env("FEATURE_GRPC_URL") || "feature-hub:50052"

config :pipelines_api,
       :pre_flight_checks_grpc_url,
       System.get_env("PRE_FLIGHT_CHECKS_GRPC_URL") || "pre-flight-checks-hub:50051"

config :pipelines_api, :audit_logging, System.get_env("AUDIT_LOGGING") == "true"

config :pipelines_api, :amqp_url, System.get_env("AMQP_URL")

# Job logs streamed at once per pod (see PipelinesAPI.Logs.Limiter).
logs_max_concurrent = String.to_integer(System.get_env("LOGS_MAX_CONCURRENT") || "8")

if logs_max_concurrent < 1 do
  raise ArgumentError,
        "LOGS_MAX_CONCURRENT must be at least 1, got #{logs_max_concurrent}"
end

config :pipelines_api, :logs_max_concurrent, logs_max_concurrent

if System.get_env("AMQP_URL") != nil do
  config :amqp,
    connections: [
      amqp: [
        url: System.get_env("AMQP_URL"),
        name: "#{System.get_env("HOSTNAME", "pipelines-api-v1alpha")}"
      ]
    ],
    channels: [
      audit: [connection: :amqp]
    ]
end

on_prem? = if(System.get_env("ON_PREM") == "true", do: true, else: false)
config :pipelines_api, on_prem?: on_prem?

# Single-tenant installs disable user-initiated org creation, mirroring the
# front app's SINGLE_TENANT flag. Read by PipelinesAPI.Organizations.Onboarding.
config :pipelines_api, single_tenant: System.get_env("SINGLE_TENANT") == "true"

feature_provider =
  if on_prem? do
    {FeatureProvider.YamlProvider,
     [
       yaml_path: System.get_env("FEATURE_YAML_PATH") || "/app/features.yml",
       agent_name: :feature_provider_pipelines_api_agent
     ]}
  else
    {PipelinesAPI.FeatureHubProvider,
     [
       cache:
         {FeatureProvider.CachexCache, name: :feature_provider_cache, ttl_ms: :timer.minutes(10)}
     ]}
  end

config :pipelines_api, feature_provider: feature_provider
