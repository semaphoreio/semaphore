defmodule Badges.Application do
  use Application

  require Logger

  def start(_type, _args) do
    http_port = Application.get_env(:badges, :http_port)

    children =
      filter_enabled([
        {web_server(http_port), enabled?("START_WEB_SERVICE")}
      ])

    children =
      children ++
        [
          {Cachex, name: :badges_cache}
        ]

    Enum.each(children, fn c ->
      Logger.info("Starting: #{inspect(c)}")
    end)

    {:ok, _} = LoggerBackends.add(Sentry.LoggerBackend)
    LoggerBackends.configure(Sentry.LoggerBackend, include_logger_metadata: true)

    log_refused_requests()

    opts = [strategy: :one_for_one, name: Badges.Supervisor, max_restarts: 1000]
    Supervisor.start_link(children, opts)
  end

  def web_server(port) do
    # The limit for the length of a URL applies while a request is read piece by piece, so
    # it depends on the size of a piece. The defaults of newer versions are larger.
    options = [port: port, transport_options: [socket_opts: [buffer: 1460]]]

    {Plug.Cowboy, scheme: :http, plug: Badges.Api, options: options}
  end

  # Plug.Cowboy does this itself only when it is started without a supervisor.
  defp log_refused_requests do
    event = [:cowboy, :request, :early_error]

    :telemetry.attach(:plug_cowboy, event, &Plug.Cowboy.handle_event/4, nil)
  end

  def enabled?(env_var) do
    System.get_env(env_var) == "true" && !IEx.started?()
  end

  def filter_enabled(list) do
    list
    |> Enum.filter(fn e -> elem(e, 1) end)
    |> Enum.map(fn e -> elem(e, 0) end)
  end
end
