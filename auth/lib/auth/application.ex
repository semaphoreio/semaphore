defmodule Auth.Application do
  @moduledoc false

  require Logger

  use Application

  def start(_type, _args) do
    port = Application.fetch_env!(:auth, :http_port)
    provider = Application.fetch_env!(:auth, :feature_provider)
    FeatureProvider.init(provider)

    Logger.info("Starting applicaiton server on localhost:#{port}")

    children =
      [
        {GRPC.Client.Supervisor, []},
        # Cowboy checks the length of the request line and of a header after each read, so the
        # size of a read is part of these limits.
        Plug.Cowboy.child_spec(
          scheme: :http,
          plug: Auth,
          options: [port: port, transport_options: [socket_opts: [buffer: 1460]]]
        ),
        %{id: Cachex, start: {Cachex, :start_link, [:grpc_api_cache, []]}},
        %{
          id: FeatureProvider.Cachex,
          start: {Cachex, :start_link, [:feature_provider_cache, []]}
        }
      ] ++ feature_provider(provider)

    {:ok, _} = LoggerBackends.add(Sentry.LoggerBackend)

    opts = [strategy: :one_for_one, name: Auth.Supervisor]
    Supervisor.start_link(children, opts)
  end

  def feature_provider(provider) do
    if System.get_env("FEATURE_YAML_PATH") != nil do
      [provider]
    else
      []
    end
  end
end
