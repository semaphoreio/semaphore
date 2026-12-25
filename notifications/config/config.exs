import Config

config :notifications, environment: Mix.env()

config :notifications, http_port: 4000
config :grpc, start_server: true

config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:module, :job_id],
  handle_otp_reports: true,
  handle_sasl_reports: true

import_config "_silent_lager.exs"

config :notifications, ecto_repos: [Notifications.Repo]

# A query that gets no connection fails after about a second. The default is twice that.
config :notifications, Notifications.Repo, queue_interval: 1_000

import_config "#{config_env()}.exs"
