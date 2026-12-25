import Config

config :logger, level: :info

# Do not print empty line between log events.
config :logger, :default_formatter,
  format: "$time [$level] $message (( $metadata))\n",
  metadata: [:extra, :reason, :file, :line]

# Lines after the first 500 in a second would be dropped silently
config :logger, :default_handler, config: [burst_limit_enable: false]
