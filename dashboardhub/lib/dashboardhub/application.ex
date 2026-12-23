defmodule Dashboardhub.Application do
  use Application
  require Logger

  alias Dashboardhub.Grpc.ExceptionLog

  # The HTTP API accepts bodies up to 8 MB. The gRPC server refuses more than 4 MB by default.
  @max_body_size 8 * 1024 * 1024

  def start(_type, _args) do
    Logger.info("Running application in #{get_env()} environment")

    # Disables too verbose logging from amqp supervisors
    :logger.add_primary_filter(
      :ignore_rabbitmq_progress_reports,
      {&:logger_filters.domain/2, {:stop, :equal, [:progress]}}
    )

    # Declares the exchange before each event, and logs that at the info level
    Logger.put_module_level(Tackle.Exchange, :warning)

    ExceptionLog.attach()

    grpc_port = Application.get_env(:dashboardhub, :grpc_port)

    children =
      filter_enabled([
        {{GRPC.Server.Supervisor,
          endpoint: Dashboardhub.Grpc.Endpoint,
          port: grpc_port,
          start_server: true,
          max_body_size: @max_body_size,
          exception_log_filter: {ExceptionLog, :log_again?}}, enabled?("GRPC_API", true)},
        {{Task.Supervisor, name: Dashboardhub.SentryEventSupervisor}, true},
        {{Dashboardhub.Repo, []}, true}
      ])

    Enum.each(children, fn c ->
      Logger.info("Starting: #{inspect(c)}")
    end)

    if get_env() == :prod do
      report_errors()
    end

    opts = [strategy: :one_for_one, name: Dashboardhub.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # The backend reports errors only, and for each warning it would print a notice of its own.
  def report_errors do
    {:ok, _} = LoggerBackends.add(Sentry.LoggerBackend)
    only_errors = {&:logger_filters.level/2, {:stop, :lt, :error}}
    :ok = :logger.add_handler_filter(LoggerBackends, :only_errors, only_errors)
  end

  def enabled?(env_var, force_in_test \\ false) do
    (force_in_test && get_env() == :test) ||
      System.get_env(env_var) == "true"
  end

  def filter_enabled(list) do
    list
    |> Enum.filter(fn e -> elem(e, 1) end)
    |> Enum.map(fn e -> elem(e, 0) end)
  end

  defp get_env do
    Application.fetch_env!(:dashboardhub, :environment)
  end
end
