defmodule Projecthub.Application do
  @moduledoc false

  use Application
  require Logger

  def start(_type, _args) do
    http_port = Application.get_env(:projecthub, :http_port)

    # The gRPC library writes two debug lines for each call that succeeds.
    :ok = Logger.put_application_level(:grpc, :info)

    Logger.info("Starting HTTP server on port #{http_port}")

    children = [
      Plug.Cowboy.child_spec(
        scheme: :http,
        plug: Projecthub.HttpApi,
        # The web server checks the length of a header and of the request line only when
        # one read does not bring all of it, so the size of a read decides what is refused.
        options: [port: http_port, transport_options: [socket_opts: [buffer: 1460]]]
      ),
      %{id: Cachex, start: {Cachex, :start_link, [:auth_cache, []]}}
    ]

    opts = [strategy: :one_for_one, name: Projecthub.Supervisor]

    unless Application.get_env(:projecthub, :enviroment) == :dev ||
             Application.get_env(:projecthub, :enviroment) == :test do
      {:ok, _} = LoggerBackends.add(Sentry.LoggerBackend)
    end

    Enum.each(children, fn c ->
      Logger.info("Starting: #{inspect(c)}")
    end)

    Supervisor.start_link(children, opts)
  end
end
