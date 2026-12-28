import Config

config :zebra, :environment, config_env()
config :zebra, rbac_timeout: 30_000

config :zebra,
  ecto_repos: [Zebra.LegacyRepo]

config :zebra, Zebra.LegacyRepo,
  migration_primary_key: [id: :uuid, type: :binary_id]

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:module, :job_id]

# By default, lines above 500 per second are dropped, and more than 200 that wait to be written
config :logger, :default_handler,
  level: :info,
  config: [burst_limit_enable: false, drop_mode_qlen: 5_000, flush_qlen: 10_000]

config :zebra, Zebra.Workers.TaskFinisher, timeout: 10_000
config :zebra, Zebra.Workers.Dispatcher, timeout: 1_000
config :zebra, Zebra.Workers.Monitor, timeout: 60_000

config :zebra, Zebra.Workers.Scheduler,
  cooldown_period: 1_000,
  batch_size: 3

config :zebra, domain: "semaphore.#{Atom.to_string(config_env())}"

config :zebra, artifacthub_api_endpoint: "localhost:50051"
config :zebra, cachehub_api_endpoint: "localhost:50051"
config :zebra, chmura_endpoint: "localhost:50051"
config :zebra, dt_api_endpoint: "localhost:50051"
config :zebra, feature_api_endpoint: "localhost:50051"
config :zebra, loghub2_api_endpoint: "localhost:50051"
config :zebra, organization_api_endpoint: "localhost:50051"
config :zebra, projecthub_api_endpoint: "localhost:50051"
config :zebra, rbac_endpoint: "localhost:50051"
config :zebra, repo_proxy_api_endpoint: "localhost:50051"
config :zebra, repository_api_endpoint: "localhost:50051"
config :zebra, self_hosted_agents_grpc_endpoint: "localhost:50051"

import_config "#{config_env()}.exs"
