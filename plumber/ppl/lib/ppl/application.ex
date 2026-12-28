defmodule Ppl.Application do
  # See http://elixir-lang.org/docs/stable/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias Plumber.Grpc.{ErrorText, ExceptionLog}

  require Logger

  def start(_type, _args) do
    Logger.info("Running plumber in #{get_env()} environment")

    Application.stop(:watchman)
    Application.ensure_all_started(:watchman)

    init_feature_provider()

    quiet_libraries()
    ExceptionLog.attach()

    # See http://elixir-lang.org/docs/stable/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Ppl.Supervisor, max_restarts: 1000]
    (children(get_env()) ++ grpc_supervisor(get_env())) |> Supervisor.start_link(opts)
  end

  # They write lines for each connection and call. A connection that fails is an error of the
  # call, and logged there.
  defp quiet_libraries do
    Logger.put_application_level(:grpc, :info)
    Logger.put_module_level(GRPC.Client.Adapters.Mint.ConnectionProcess, :none)
  end

  defp init_feature_provider() do
    case Application.get_env(:ppl, :feature_provider) do
      nil -> :ok
      provider -> FeatureProvider.init(provider)
    end
  end

  def children(:test) do
    [
      {Looper.Publisher.AMQP, amqp_url()},
      Supervisor.child_spec({Ppl.Grpc.InFlightCounter, in_flight_counter_args(:describe)},
        id: InFlightCounterDescribe
      ),
      Supervisor.child_spec({Ppl.Grpc.InFlightCounter, in_flight_counter_args(:list)},
        id: InFlightCounterList
      ),
      %{id: :feature_cache, start: {Cachex, :start_link, [:feature_cache, []]}},
      %{id: Ppl.Cache, start: {Ppl.Cache, :start_link, []}, type: :supervisor},
      # Closed at once, so that nothing that still runs gets an error from it while the others
      # stop, and takes that for a result.
      Supervisor.child_spec(Ppl.EctoRepo, shutdown: :brutal_kill)
    ] ++ feature_provider_children()
  end

  def children(_), do: Enum.concat(children(:test), children_())

  # The YAML provider keeps the parsed feature file in a supervised Agent;
  # the FeatureHub provider needs no process of its own.
  def feature_provider_children do
    case Application.get_env(:ppl, :feature_provider) do
      {FeatureProvider.YamlProvider, _opts} = provider -> [provider]
      _ -> []
    end
  end

  # The library refuses requests of more than 4 MB, and more than 100 at a time on one
  # connection, if nothing else is set.
  defp grpc_supervisor(env) do
    [
      {GRPC.Server.Supervisor,
       servers: grpc_servers(env),
       port: 50_053,
       start_server: true,
       max_body_size: 16 * 1024 * 1024,
       adapter_opts: [
         max_concurrent_streams: :infinity,
         stream_handlers: [ErrorText, :grpc_stream_h]
       ],
       exception_log_filter: {ExceptionLog, :log_again?}}
    ]
  end

  defp grpc_servers(:test),
    do:
      [
        Test.Support.Mocks.UserServer,
        Test.Support.Mocks.PFCServer,
        Test.Support.Mocks.OrgServer,
        Test.Support.Mocks.FeatureServer
      ] ++ grpc_servers()

  defp grpc_servers(_), do: grpc_servers()

  defp grpc_servers,
    do: [Ppl.Grpc.Server, Plumber.WorkflowAPI.Server, Ppl.Admin.Server, Ppl.Grpc.HealthCheck]

  def children_ do
    [
      Ppl.Sup.STM,
      worker(Ppl.OrgEventsConsumer)
    ]
    |> maybe_add_retention_workers()
  end

  defp maybe_add_retention_workers(children) do
    policy_enabled = retention_policy_enabled?()
    deleter_enabled = retention_deleter_enabled?()

    if policy_enabled or deleter_enabled do
      children = children ++ [worker(Ppl.Retention.StateAgent)]

      children =
        if policy_enabled do
          children ++ [worker(Ppl.Retention.Policy.Worker)]
        else
          Logger.info("[Retention] Policy.Worker disabled via config")
          children
        end

      if deleter_enabled do
        children ++ [worker(Ppl.Retention.Deleter.Worker)]
      else
        Logger.info("[Retention] Deleter.Worker disabled via config")
        children
      end
    else
      Logger.info("[Retention] All retention workers disabled via config")
      children
    end
  end

  defp retention_policy_enabled? do
    config = Application.get_env(:ppl, Ppl.Retention.Policy.Worker, [])
    Keyword.get(config, :enabled, false)
  end

  defp retention_deleter_enabled? do
    config = Application.get_env(:ppl, Ppl.Retention.Deleter.Worker, [])
    Keyword.get(config, :enabled, false)
  end

  defp worker(module), do: %{id: module, start: {module, :start_link, []}}

  defp get_env, do: Application.get_env(:ppl, :environment)

  defp amqp_url, do: System.get_env("RABBITMQ_URL")

  defp in_flight_counter_args(type), do: [type: type, limit: in_flight_counter_limit(type)]

  defp in_flight_counter_limit(type) do
    up_type = type |> Atom.to_string() |> String.upcase()

    "IN_FLIGHT_#{up_type}_LIMIT"
    |> System.get_env()
    |> String.to_integer()
  end
end
