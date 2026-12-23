defmodule Auth.FeatureClient do
  @moduledoc """
  Client for communication with the Feature service.
  """
  require Logger

  alias InternalApi.Feature.{
    ListOrganizationFeaturesRequest,
    ListOrganizationMachinesRequest
  }

  alias InternalApi.Feature

  alias Util

  def list_organization_features(org_id),
    do: grpc_call(%ListOrganizationFeaturesRequest{org_id: org_id}, :list_organization_features)

  def list_organization_machines(org_id),
    do: grpc_call(%ListOrganizationMachinesRequest{org_id: org_id}, :list_organization_machines)

  defp grpc_call(request, action) do
    Watchman.benchmark("feature_hub.#{action}.duration", fn ->
      # The cache waits for this call without a time limit, so it must return even if the
      # call ends with an exit: run it in a process of its own.
      case Wormhole.capture(fn -> call(request, action) end, timeout: call_timeout()) do
        {:ok, result} -> result
        {:error, _} = error -> error
      end
      |> tap(fn
        {:ok, _} -> Watchman.increment("feature_hub.#{action}.success")
        {:error, _} -> Watchman.increment("feature_hub.#{action}.failure")
      end)
    end)
  end

  defp call(request, action) do
    options = [metadata: metadata(), timeout: timeout()]
    endpoint = Application.fetch_env!(:auth, :feature_grpc_endpoint)

    case Auth.GrpcConnection.with_channel(
           endpoint,
           &{:ok, apply(Feature.FeatureService.Stub, action, [&1, request, options])}
         ) do
      {:ok, result} ->
        result

      {:error, err} = error ->
        Logger.error("""
        Unexpected error when connecting to Featurehub: #{inspect(err)}
        """)

        error
    end
  end

  # Longer than opening a connection and the call together.
  defp call_timeout do
    7_000
  end

  defp timeout do
    500
  end

  defp metadata do
    nil
  end
end
