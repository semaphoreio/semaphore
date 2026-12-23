# This file is responsible for configuring your application
# and its dependencies with the aid of the Mix.Config module.
import Config

# This configuration is loaded before any dependency and is restricted
# to this project. If another project depends on this project, this
# file won't be loaded nor affect the parent project. For this reason,
# if you want to provide default values for your application for
# 3rd-party users, it should be done in your "mix.exs" file.

# You can configure your application as:
#
#     config :pre_flight_checks, key: :value
#
# and access this configuration in your application as:
#
#     Application.get_env(:pre_flight_checks, :key)
#
# You can also configure a 3rd-party app:
#
#     config :logger, level: :info
#

# It is also possible to import configuration files, relative to this
# directory. For example, you can emulate configuration per environment
# by uncommenting the line below and defining dev.exs, test.exs and such.
# Configuration from the imported file will override the ones defined
# here (which is why it is important to import them last).
#
#     import_config "#{Mix.env}.exs"

config :pre_flight_checks,
  ecto_repos: [PreFlightChecks.EctoRepo]

config :pre_flight_checks, PreFlightChecks.EctoRepo,
  migration_primary_key: [name: :id, type: :binary_id],
  migration_timestamps: [type: :utc_datetime],
  # A call that gets no connection fails after about a second. The default is twice that.
  queue_interval: 1_000,
  loggers: [
    # {Ecto.LogEntry, :log, [:debug]}
  ]

# Do not print empty line between log events.
config :logger, :default_formatter, format: "$time $metadata[$level] $message\n"

# By default the log handler drops lines when there are more than 500 in a second.
config :logger, :default_handler, config: [burst_limit_enable: false]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{Mix.env()}.exs"
