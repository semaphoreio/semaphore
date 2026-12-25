import Config

config :secrethub, :environment, config_env()

# Configures Elixir's Logger
config :logger, level: :info

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:module, :job_id]

# The output has a level of its own, so lowering the level of the logger prints no debug lines.
# Without `burst_limit_enable`, lines after the first 500 in a second are dropped silently.
config :logger, :default_handler, level: :info, config: [burst_limit_enable: false]

# Without this, jose takes the JSON module of Erlang, which reads some tokens in another way.
config :jose, json_module: Jason

config :secrethub, openid_connect_http_port: 5000
config :secrethub, openid_keys_cache_max_age_in_s: 0
config :secrethub, grpc_port: 50_051

config :secrethub,
  rbac_grpc_endpoint: "127.0.0.1:50051",
  feature_api_endpoint: "127.0.0.1:50051",
  projecthub_grpc_endpoint: "127.0.0.1:50051"

config :secrethub, ecto_repos: [Secrethub.Repo]

# A query that gets no connection fails after about a second. The default is twice that.
config :secrethub, Secrethub.Repo, queue_interval: 1_000

import_config "#{config_env()}.exs"
