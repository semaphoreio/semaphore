defmodule PipelinesAPI.Application do
  # See http://elixir-lang.org/docs/stable/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias PipelinesAPI.Util.Config

  def start(_type, _args) do
    quiet_libraries()
    "K8S_NAMESPACE" |> Config.set_watchman_prefix("ppl-api") |> Config.restart_app()

    provider = Application.fetch_env!(:pipelines_api, :feature_provider)
    FeatureProvider.init(provider)
    on_prem? = Application.fetch_env!(:pipelines_api, :on_prem?)

    children =
      [
        # The web server checks the length of a header and of the request line only when one
        # read doesn't bring all of it, so the size of a read decides what is refused.
        {Plug.Cowboy,
         scheme: :http,
         plug: PipelinesAPI.Router,
         options: [port: 4004, transport_options: [socket_opts: [buffer: 1460]]]},
        %{
          id: :feature_provider_cache,
          start: {Cachex, :start_link, [:feature_provider_cache, []]}
        },
        %{
          id: :project_api_cache,
          start: {Cachex, :start_link, [:project_api_cache, []]}
        }
      ] ++ maybe_feature_provider_invalidator() ++ if on_prem?, do: [provider], else: []

    # See http://elixir-lang.org/docs/stable/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: PipelinesAPI.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # They write lines for each connection and call. A connection that fails is an error of the
  # call, and logged there.
  defp quiet_libraries do
    Logger.put_application_level(:grpc, :info)
    Logger.put_module_level(GRPC.Client.Adapters.Mint.ConnectionProcess, :none)
  end

  defp maybe_feature_provider_invalidator do
    case Application.get_env(:pipelines_api, :amqp_url) do
      nil -> []
      "" -> []
      _ -> [PipelinesAPI.FeatureProviderInvalidatorWorker]
    end
  end
end
