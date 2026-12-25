import Config

# Do not print empty line between log events.
config :logger, :default_formatter, format: "$time $metadata[$level] $message\n"

# Without this the handler drops, silently, what comes after 500 lines in a second.
config :logger, :default_handler, config: [burst_limit_enable: false]

# A failed call is logged with its exception, and Sentry.Grpc has already reported it.
config :sentry, filter: BranchHub.SentryFilter

config :branch_hub, ecto_repos: [BranchHub.Repo]

config :branch_hub, BranchHub.Repo, migration_primary_key: [id: :uuid, type: :binary_id]

# A query that gets no connection fails after two to three seconds. The default is twice that.
config :branch_hub, BranchHub.Repo, queue_interval: 1_000

import_config "#{Mix.env()}.exs"
