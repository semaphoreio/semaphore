import Config

config :auth, http_port: 4000

# Without this, jose takes the JSON module of Erlang, which decodes null as :null and not as nil.
config :jose, json_module: Jason

import_config "#{config_env()}.exs"
