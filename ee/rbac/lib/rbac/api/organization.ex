defmodule Rbac.Api.Organization do
  require Logger
  alias InternalApi.Organization

  def find_by_username(username) do
    req = %Organization.DescribeRequest{org_username: username}
    describe_organization(req)
  end

  def find_by_id(org_id) do
    req = %Organization.DescribeRequest{org_id: org_id}
    describe_organization(req)
  end

  defp describe_organization(req) do
    {:ok, grpc_result} =
      with_channel(fn channel ->
        Logger.info("Sending Organization describe request: #{inspect(req)}")

        {:ok, Organization.OrganizationService.Stub.describe(channel, req, timeout: 30_000)}
      end)

    Logger.info("Received Organization describe response: #{inspect(grpc_result)}")

    case grpc_result do
      {:ok, res} when res.status.code == :OK ->
        {:ok, res.organization}

      {:error, _} ->
        {:error, :not_found}
    end
  end

  def update(organization) do
    req = %Organization.UpdateRequest{organization: organization}

    {:ok, grpc_result} =
      with_channel(fn channel ->
        Logger.info("Sending Organization update request: #{inspect(req)}")

        {:ok, Organization.OrganizationService.Stub.update(channel, req, timeout: 30_000)}
      end)

    Logger.info("Received Organization update response: #{inspect(grpc_result)}")

    case grpc_result do
      {:ok, res} -> {:ok, res.organization}
      {:error, error} -> {:error, error}
    end
  end

  defp with_channel(callback) do
    :rbac
    |> Application.fetch_env!(:organization_grpc_endpoint)
    |> Rbac.GrpcConnection.with_channel(callback)
  end
end
