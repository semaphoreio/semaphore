defmodule Dashboardhub.Auth do
  @moduledoc """
  Checks the caller's organization permissions with the RBAC service.

  The caller is authorized only when RBAC answers and the answer contains the
  permission. A missing organization or user id is a refusal, and a failed RBAC
  call is reported as unavailable; neither ever authorizes the request.
  """

  require Logger

  alias InternalApi.RBAC.ListUserPermissionsRequest
  alias InternalApi.RBAC.RBAC.Stub

  @view_permission "organization.dashboards.view"
  @manage_permission "organization.dashboards.manage"

  @timeout 30_000

  @type result ::
          {:ok, :authorized} | {:error, :permission_denied} | {:error, :authorization_unavailable}

  @spec authorize_view(String.t() | nil, String.t() | nil) :: result()
  def authorize_view(org_id, user_id), do: authorize(org_id, user_id, @view_permission)

  @spec authorize_manage(String.t() | nil, String.t() | nil) :: result()
  def authorize_manage(org_id, user_id), do: authorize(org_id, user_id, @manage_permission)

  defp authorize(org_id, user_id, _permission) when org_id in [nil, ""] or user_id in [nil, ""],
    do: {:error, :permission_denied}

  defp authorize(org_id, user_id, permission) do
    Watchman.benchmark("dashboardhub.authorize.duration", fn ->
      request = %ListUserPermissionsRequest{org_id: org_id, user_id: user_id}

      with {:ok, channel} <- GRPC.Stub.connect(rbac_endpoint()),
           {:ok, response} <- Stub.list_user_permissions(channel, request, timeout: @timeout) do
        if permission in response.permissions,
          do: {:ok, :authorized},
          else: {:error, :permission_denied}
      else
        error ->
          Logger.error(
            "Listing permissions failed org_id=#{inspect(org_id)} user_id=#{inspect(user_id)}: #{inspect(error)}"
          )

          {:error, :authorization_unavailable}
      end
    end)
  end

  defp rbac_endpoint, do: Application.fetch_env!(:dashboardhub, :rbac_grpc_endpoint)
end
