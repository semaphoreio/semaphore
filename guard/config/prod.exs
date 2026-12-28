import Config

config :guard, environment: :prod

# hackney adds these options to its own, with which it checks the certificate
hackney =
  {Tesla.Adapter.Hackney,
   ssl_options: [
     cb_info: {Guard.Utils.TlsTransport, :tcp, :tcp_closed, :tcp_error, :tcp_passive}
   ]}

config :oauth2, adapter: hackney

config :tesla, adapter: hackney

config :guard, :github_app_install_url, "https://github.com/settings/apps/new"
