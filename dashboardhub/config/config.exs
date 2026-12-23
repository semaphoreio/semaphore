import Config

# Without this the handler drops, silently, what comes after 500 lines in a second.
config :logger, :default_handler, config: [burst_limit_enable: false]

config :dashboardhub, grpc_port: 50_051

config :dashboardhub, ecto_repos: [Dashboardhub.Repo]

config :dashboardhub, Dashboardhub.Repo,
  adapter: Ecto.Adapters.Postgres,
  parameters: [application_name: "dashboardhub"],
  loggers: [
    {Ecto.LogEntry, :log, [:debug]}
  ]

if System.get_env("AMQP_URL") != nil do
  config :amqp,
    connections: [
      amqp: [url: System.get_env("AMQP_URL")]
    ],
    channels: [
      dashboardhub: [connection: :amqp]
    ]
end

import_config "#{config_env()}.exs"
