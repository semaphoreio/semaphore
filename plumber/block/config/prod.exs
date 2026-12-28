import Config

config :block, environment: :prod

config :logger, level: :info

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n"
