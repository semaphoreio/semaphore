defmodule PipelinesAPI.FeatureProviderInvalidatorWorker do
  require Logger

  @moduledoc """
  This module consumes RabbitMQ feature and machine state change events
  and invalidates features and machines caches.
  """

  use Tackle.Multiconsumer,
    url: Application.get_env(:pipelines_api, :amqp_url),
    service: "pipelines_api",
    routes: [
      {"feature_exchange", "machines_changed", :machines_changed},
      {"feature_exchange", "organization_machines_changed", :organization_machines_changed},
      {"feature_exchange", "features_changed", :features_changed},
      {"feature_exchange", "organization_features_changed", :organization_features_changed}
    ],
    # This queue is used to consume events from the feature exchange.
    # It is declared as non-durable, auto-delete and exclusive.
    # This means that the queue will be deleted when the consumer disconnects.
    # This is the desired behavior because events invalidate pod-level caches.
    queue: :dynamic,
    queue_opts: [
      durable: false,
      auto_delete: true,
      exclusive: true
    ],
    # a literal value makes the compiler warn about the conditions in the library
    dead_letter_queue: Application.get_env(:pipelines_api, :tackle_dead_letter_queue, true),
    connection_id: PipelinesAPI.FeatureProviderInvalidatorWorker

  def machines_changed(_message) do
    log("invalidating machines")
    {:ok, _} = FeatureProvider.list_machines(reload: true)
    :ok
  end

  def organization_machines_changed(message) do
    event = InternalApi.Feature.OrganizationMachinesChanged.decode(message)
    log("invalidating machines for org #{event.org_id}")
    {:ok, _} = FeatureProvider.list_machines(reload: true, param: event.org_id)
    :ok
  end

  def features_changed(_message) do
    log("invalidating features")
    {:ok, _} = FeatureProvider.list_features(reload: true)
    :ok
  end

  def organization_features_changed(message) do
    event = InternalApi.Feature.OrganizationFeaturesChanged.decode(message)
    log("invalidating features for org #{event.org_id}")
    {:ok, _} = FeatureProvider.list_features(reload: true, param: event.org_id)
    :ok
  end

  defp log(message) do
    Logger.info("[FEATURE PROVIDER INVALIDATOR WORKER] #{message}")
  end
end
