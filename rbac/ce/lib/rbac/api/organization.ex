defmodule Rbac.Api.Organization do
  require Logger
  alias InternalApi.Organization

  def get(id) do
    req = %Organization.DescribeRequest{org_id: id}
    endpoint = Application.fetch_env!(:rbac, :organization_grpc_endpoint)

    {:ok, grpc_result} =
      Rbac.GrpcConnection.with_channel(endpoint, fn channel ->
        Logger.info("Sending Organization describe request for org id: #{id}")
        Logger.info(inspect(req))

        {:ok, Organization.OrganizationService.Stub.describe(channel, req, timeout: 30_000)}
      end)

    Logger.info("Received Organization describe response")
    Logger.info(inspect(grpc_result))

    case grpc_result do
      {:ok, res} when res.status.code == :OK ->
        {:ok, res.organization}

      {:error, _} ->
        {:error, :not_found}
    end
  end
end
