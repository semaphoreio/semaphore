import Config

config :notifications, environment: Mix.env()

config :notifications, http_port: 4000

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:module, :job_id]

# Without this, lines after the first 500 in a second are dropped silently.
config :logger, :default_handler, config: [burst_limit_enable: false]

config :notifications, ecto_repos: [Notifications.Repo]

# A query that gets no connection fails after about a second. The default is twice that.
config :notifications, Notifications.Repo, queue_interval: 1_000

import_config "#{config_env()}.exs"
