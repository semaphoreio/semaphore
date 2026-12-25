# This file is responsible for configuring your application
# and its dependencies with the aid of the Mix.Config module.
import Config

config :gofer, ecto_repos: [Gofer.EctoRepo]

# Queries are refused once each of them has waited longer than queue_target for a whole
# queue_interval (both in milliseconds). All followed pipelines ask at the same time after
# a start, so queue_target has to cover that burst.
config :gofer, Gofer.EctoRepo,
  queue_target: 500,
  queue_interval: 1_000,
  migration_timestamps: [type: :naive_datetime_usec],
  loggers: [
    # {Ecto.LogEntry, :log, [:debug]}
  ]

config :watchman,
  host: "localhost",
  port: 8125,
  prefix: "gofer.env-missing"

config :vmstats,
  sink: Gofer.VmstatsWatchmanSink,
  interval: 10_000

# Mappings to function definitions for functions available in when condition DSL
config :when, change_in: {Gofer.ChangeInResolver, :change_in, [1, 2]}

# Time to wait for plumber response
config :gofer, plumber_grpc_timeout: 6_000

# Time to wait betwween two plumber describe calls
config :gofer, pipeline_describe_pool_period: 5_000

# How long after pipeline is done should we try to auto-trigger targets (in seconds)
config :gofer, auto_trigger_deadline: 300

# Time to wait betwween two metric reports of engine process counts
config :gofer, engine_metrics_pool_period: 50_000

# This configuration is loaded before any dependency and is restricted
# to this project. If another project depends on this project, this
# file won't be loaded nor affect the parent project. For this reason,
# if you want to provide default values for your application for
# 3rd-party users, it should be done in your "mix.exs" file.

# You can configure your application as:
#
#     config :gofer, key: :value
#
# and access this configuration in your application as:
#
#     Application.get_env(:gofer, :key)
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
import_config "#{Mix.env()}.exs"
