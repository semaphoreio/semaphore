defmodule RepositoryHub.FeatureHubProvider do
  @moduledoc """
  Fetches feature flags from the Feature gRPC service (FeatureHub).

  Used as the production provider for `FeatureProvider`. Talks to the
  `InternalApi.Feature.FeatureService` over gRPC and caches results via
  `FeatureProvider.CachexCache`.

  Errors that mean FeatureHub can't be reached (a failed connection, gRPC
  `UNAVAILABLE` or `DEADLINE_EXCEEDED`) are returned as
  `{:error, {:unavailable, reason}}`, so the cache's circuit breaker opens on
  them. Any other error is returned as is.
  """

  use FeatureProvider.Provider
  require Logger

  alias InternalApi.Feature.{
    OrganizationFeature,
    Feature,
    Availability
  }

  alias InternalApi.Feature.FeatureService.Stub

  @unavailable_statuses [GRPC.Status.unavailable(), GRPC.Status.deadline_exceeded()]

  @impl FeatureProvider.Provider
  def provide_features(org_id, _opts \\ [])

  def provide_features(nil, _opts) do
    list_features()
    |> case do
      {:ok, response} ->
        response.features
        |> build_features()

      error ->
        Logger.error("FeatureHubProvider.provide_features error: #{inspect(error)}")
        error
    end
  end

  def provide_features(org_id, _opts) do
    list_organization_features(org_id)
    |> case do
      {:ok, response} ->
        response.organization_features
        |> build_features()

      error ->
        Logger.error("FeatureHubProvider.provide_features error: #{inspect(error)}")
        error
    end
  end

  defp build_features(grpc_features) do
    grpc_features
    |> Enum.map(&feature_from_grpc/1)
    |> Enum.filter(&FeatureProvider.Feature.visible?/1)
    |> then(&{:ok, &1})
  end

  defp list_organization_features(org_id) do
    opts = [timeout: 3000]

    channel()
    |> case do
      {:ok, channel} ->
        request = %InternalApi.Feature.ListOrganizationFeaturesRequest{org_id: org_id}

        try do: Stub.list_organization_features(channel, request, opts) |> classify_error(),
            after: connector().disconnect(channel)

      {:error, reason} ->
        {:error, {:unavailable, reason}}
    end
  end

  defp list_features do
    opts = [timeout: 3000]

    channel()
    |> case do
      {:ok, channel} ->
        request = %InternalApi.Feature.ListFeaturesRequest{}

        try do: Stub.list_features(channel, request, opts) |> classify_error(),
            after: connector().disconnect(channel)

      {:error, reason} ->
        {:error, {:unavailable, reason}}
    end
  end

  defp classify_error({:error, %GRPC.RPCError{status: status} = error}) when status in @unavailable_statuses,
    do: {:error, {:unavailable, error}}

  defp classify_error(result), do: result

  @impl FeatureProvider.Provider
  def provide_machines(_org_id, _opts \\ []) do
    {:ok, []}
  end

  defp channel do
    Application.fetch_env!(:repository_hub, :feature_grpc_endpoint)
    |> connector().connect()
  end

  defp connector, do: Application.get_env(:repository_hub, :grpc_connector, RepositoryHub.GrpcConnection)

  defp feature_from_grpc(%OrganizationFeature{feature: feature, availability: availability}) do
    %FeatureProvider.Feature{
      name: feature.name,
      type: feature.type,
      description: feature.description,
      quantity: quantity_from_availability(availability),
      state: state_from_availability(availability)
    }
  end

  defp feature_from_grpc(%Feature{availability: availability} = feature) do
    %FeatureProvider.Feature{
      name: feature.name,
      type: feature.type,
      description: feature.description,
      quantity: quantity_from_availability(availability),
      state: state_from_availability(availability)
    }
  end

  defp quantity_from_availability(%Availability{quantity: quantity}) do
    quantity
  end

  defp state_from_availability(%Availability{state: state}) do
    state
    |> case do
      :ENABLED -> :enabled
      :HIDDEN -> :disabled
      :ZERO_STATE -> :zero_state
    end
  end
end
