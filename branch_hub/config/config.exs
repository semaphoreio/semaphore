import Config

# Do not print empty line between log events.
config :logger, :default_formatter, format: "$time $metadata[$level] $levelpad$message\n"

# A failed call is logged with its exception, and Sentry.Grpc has already reported it.
config :sentry, filter: BranchHub.SentryFilter

config :branch_hub, ecto_repos: [BranchHub.Repo]

config :branch_hub, BranchHub.Repo, migration_primary_key: [id: :uuid, type: :binary_id]

import_config "#{Mix.env()}.exs"
