# This file is responsible for configuring your application
# and its dependencies with the aid of the Mix.Config module.
import Config

config :watchman,
  host: "localhost",
  port: 8125,
  prefix: "periodic-sch.env-missing"

config :vmstats,
  sink: Scheduler.VmstatsWatchmanSink,
  interval: 10_000

config :scheduler,
  ecto_repos: [Scheduler.PeriodicsRepo, Scheduler.FrontRepo]

# A query that gets no connection fails after about a second. The default is twice that.
config :scheduler, Scheduler.PeriodicsRepo,
  migration_timestamps: [type: :naive_datetime_usec],
  pool_size: 2,
  queue_interval: 1_000

config :scheduler, Scheduler.FrontRepo, pool_size: 2, queue_interval: 1_000

config :scheduler, Scheduler.Workers.QuantumScheduler, timeout: 16_000

# disable logging of ecto queries
config :logger, level: :info
# for debugging queries
# config :logger, level: :debug

config :logger, :default_formatter,
  metadata: [
    :event,
    :periodic_id,
    :parameter_name,
    :reason,
    :source
  ]

# Without this, lines after the first 500 in a second are dropped silently.
config :logger, :default_handler, config: [burst_limit_enable: false]

import_config "#{config_env()}.exs"
