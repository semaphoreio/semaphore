import Config

config :badges, projecthub_grpc_endpoint: "127.0.0.1:50052"
config :badges, plumber_grpc_endpoint: "127.0.0.1:50052"

# The gRPC client writes debug lines for every call.
config :logger, level: :info

import_config "#{config_env()}.exs"
