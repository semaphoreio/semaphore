defmodule Secrethub.Application do
  @moduledoc false

  use Application
  require Cachex.Spec
  require Logger

  # Only the dev and test builds have these modules, and only they start them.
  @compile {:no_warn_undefined, [FunRegistry, Support.FakeServices]}

  alias Secrethub.Grpc.{ErrorText, ExceptionLog, HealthCheck}

  # The server refuses requests of more than 4 MB by default
  @max_body_size 16 * 1024 * 1024

  def start_internal_grpc?, do: (System.get_env("START_INTERNAL_GRPC_API") || "true") == "true"
  def start_public_grpc?, do: (System.get_env("START_PUBLIC_GRPC_API") || "true") == "true"

  def start_deletion_consumer?,
    do: (System.get_env("START_DELETION_CONSUMER") || "true") == "true"

  def start_openid_connect_services?,
    do: (System.get_env("START_OPENID_CONNECT_HTTP_API") || "true") == "true"

  def start_openid_key_manager?,
    do: (System.get_env("START_OPENID_KEY_MANAGER") || "true") == "true"

  def start_stub_grpc_services?,
    do:
      Application.get_env(:secrethub, :environment) == :test ||
        Application.get_env(:secrethub, :environment) == :dev

  def start(_type, _args) do
    stub_external_grpc_apis()

    {:ok, _} = LoggerBackends.add(Sentry.LoggerBackend)

    # The client writes two lines per call at the debug level
    Logger.put_application_level(:grpc, :info)
    ExceptionLog.attach()

    provider = Application.fetch_env!(:secrethub, :feature_provider)
    FeatureProvider.init(provider)

    children = [
      # A consumer that still works keeps its database connection until it is stopped itself
      Supervisor.child_spec({Secrethub.Repo, []}, shutdown: :brutal_kill),
      {Secrethub.FeatureProviderInvalidatorWorker, []},
      %{id: :auth_cache, start: {Cachex, :start_link, [:auth_cache, []]}},
      %{id: :feature_cache, start: {Cachex, :start_link, [:feature_cache, []]}},
      %{
        id: :oidc_usage,
        start:
          {Cachex, :start_link,
           [:oidc_usage, [expiration: Cachex.Spec.expiration(default: :timer.hours(24))]]}
      }
    ]

    children =
      children ++
        grpc_services() ++
        openid_connect_services() ++
        openid_key_manager() ++ workers() ++ feature_provider(provider)

    opts = [strategy: :one_for_one, name: Secrets.Supervisor, max_restarts: 1000]
    Supervisor.start_link(children, opts)
  end

  def stub_external_grpc_apis do
    if start_stub_grpc_services?() do
      {:ok, _} = FunRegistry.start()

      if Application.get_env(:secrethub, :environment) == :dev do
        Support.FakeServices.stub_responses()
      end
    end
  end

  defp workers do
    if start_deletion_consumer?() do
      [Secrethub.Workers.OwnerDeletedConsumer]
    else
      []
    end
  end

  defp openid_key_manager do
    if start_openid_key_manager?() do
      keys_path = Application.fetch_env!(:secrethub, :openid_keys_path)

      [
        {Secrethub.OpenIDConnect.KeyManager,
         [
           name: :openid_keys,
           keys_path: keys_path
         ]}
      ]
    else
      []
    end
  end

  defp openid_connect_services do
    if start_openid_connect_services?() do
      port = Application.get_env(:secrethub, :openid_connect_http_port)

      Logger.info("Starting Open ID Connect HTTP server on port #{port}")

      [
        Plug.Cowboy.child_spec(
          scheme: :http,
          plug: Secrethub.OpenIDConnect.HTTPServer,
          # The limits for the length of a request line and of a header depend on this buffer
          options: [port: port, transport_options: [socket_opts: [buffer: 1460]]]
        )
      ]
    else
      []
    end
  end

  defp grpc_services do
    services = [HealthCheck]

    services =
      services ++
        if start_internal_grpc?() do
          [Secrethub.InternalGrpcApi]
        else
          []
        end

    services =
      services ++
        if start_public_grpc?() do
          [Secrethub.PublicGrpcApi, Secrethub.ProjectSecretsPublicApi]
        else
          []
        end

    services =
      services ++
        if start_stub_grpc_services?() do
          [
            Support.FakeServices.FeatureService,
            Support.FakeServices.ProjecthubService,
            Support.FakeServices.RbacService
          ]
        else
          []
        end

    grpc_port = Application.get_env(:secrethub, :grpc_port)

    Logger.info("Starting GRPC APIs (#{inspect(services)}) on port #{grpc_port}")

    options = [
      servers: services,
      port: grpc_port,
      start_server: true,
      max_body_size: @max_body_size,
      adapter_opts: [
        max_concurrent_streams: :infinity,
        stream_handlers: [ErrorText, :grpc_stream_h]
      ],
      exception_log_filter: {ExceptionLog, :log_again?}
    ]

    [{GRPC.Server.Supervisor, options}]
  end

  def feature_provider(provider) do
    if System.get_env("FEATURE_YAML_PATH") != nil do
      [provider]
    else
      []
    end
  end
end
