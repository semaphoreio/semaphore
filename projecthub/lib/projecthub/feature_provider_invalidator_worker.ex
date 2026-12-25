defmodule Projecthub.FeatureProviderInvalidatorWorker do
  require Logger

  @doc """
  This module consumes RabbitMQ feature and machine state change events
  and invalidates features and machines caches.
  """

  use Tackle.Multiconsumer,
    url: Application.get_env(:projecthub, :amqp_url),
    service: "projecthub",
    routes: [
      {"feature_exchange", "features_changed", :features_changed},
      {"feature_exchange", "organization_features_changed", :organization_features_changed}
    ],
    # The name of the exchange is a part of the names of the queues, which all instances share
    service_per_exchange: true,
    # Not written as a value, because the library's check of it would be an unreachable branch
    dead_letter_queue: Application.get_env(:projecthub, :tackle_dead_letter_queue, true)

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
