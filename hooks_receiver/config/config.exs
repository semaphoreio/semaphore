import Config

config :hooks_receiver, :environment, config_env()

config :watchman,
  host: "localhost",
  port: 8125,
  prefix: "hooks_receiver.test"

# Number of log lines per second
config :logger, :console, max_buffer: 100

# Do not log debug info
config :logger, level: :info

# Log requests that are refused because they are too large (413) next to the failed ones
config :plug_cowboy, :log_exceptions_with_status_code, [413..413, 500..599]

if Mix.env() == :prod do
  config :hooks_receiver, domain: System.get_env("BASE_DOMAIN")
else
  config :hooks_receiver, domain: "semaphoretest.test"
end

import_config "#{config_env()}.exs"
