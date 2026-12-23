import Config

config :audit, :environment, config_env()

config :logger, :default_formatter,
  format: "\n$time $metadata[$level] $message",
  metadata: [:module, :job_id, :ctx]

# Without the second setting, lines after the first 500 in a second are dropped silently.
config :logger, :default_handler,
  level: :info,
  config: [burst_limit_enable: false]

if config_env() == :test do
  config :audit, Audit.Repo, pool: Ecto.Adapters.SQL.Sandbox

  config :junit_formatter,
    automatic_create_dir?: true,
    report_dir: "./out",
    report_file: "test-reports.xml",
    print_report_file: true,
    include_filename?: true,
    include_file_line?: true
end

config :audit, ecto_repos: [Audit.Repo]

# A call that gets no connection fails after about a second. The default is twice that.
config :audit, Audit.Repo, queue_interval: 1_000

# hackney 1 leaves the body unread, and its connection in use, unless it is told to read it
config :ex_aws,
  json_codec: Poison,
  hackney_opts: [recv_timeout: 30_000, with_body: true]
