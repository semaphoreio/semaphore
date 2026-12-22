defmodule Projecthub.Organization do
  alias InternalApi.Organization.OrganizationService.Stub, as: Client
  alias InternalApi.Organization.RepositoryIntegratorsRequest
  alias Projecthub.{GrpcConnection, RequestValidator}

  require Logger

  def primary_integration_type(org_id) do
    {:ok, channel} = get_channel()
    req = %RepositoryIntegratorsRequest{org_id: org_id}

    case Client.repository_integrators(channel, RequestValidator.validate!(req), timeout: 30_000) do
      {:ok, res} ->
        res.primary

      _ ->
        0
    end
  end

  defp get_channel do
    GrpcConnection.connect(Application.fetch_env!(:projecthub, :organization_grpc_endpoint))
  end
end
