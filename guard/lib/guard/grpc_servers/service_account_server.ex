defmodule Guard.GrpcServers.ServiceAccountServer do
  use GRPC.Server,
    service: InternalApi.ServiceAccount.ServiceAccountService.Service,
    codecs: [Guard.Grpc.Messages]

  require Logger

  import Guard.Utils, only: [grpc_error!: 2, validate_uuid!: 1]
  import Guard.GrpcServers.Utils, only: [observe_and_log: 3]

  alias Guard.Store.ServiceAccount
  alias Guard.Api.Organization
  alias Google.Protobuf.Timestamp
  alias InternalApi.ServiceAccount, as: ServiceAccountPB

  @spec create(ServiceAccountPB.CreateRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.CreateResponse.t()
  def create(
        %ServiceAccountPB.CreateRequest{
          org_id: org_id,
          name: name,
          description: description,
          creator_id: creator_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.create",
      %{
        org_id: org_id,
        name: name,
        description: description,
        creator_id: creator_id
      },
      fn ->
        validate_uuid!(org_id)
        validate_uuid!(creator_id)

        if String.trim(name) == "" do
          grpc_error!(:invalid_argument, "Service account name cannot be empty")
        end

        case Organization.fetch(org_id) do
          nil ->
            grpc_error!(:not_found, "Organization #{org_id} not found")

          _organization ->
            params = %{
              org_id: org_id,
              name: String.trim(name),
              description: String.trim(description || ""),
              creator_id: creator_id
            }

            case Guard.ServiceAccount.Actions.create(params) do
              {:ok, %{service_account: service_account, api_token: api_token}} ->
                %ServiceAccountPB.CreateResponse{
                  service_account: map_service_account(service_account),
                  api_token: api_token
                }

              {:error, errors} ->
                Logger.error("Failed to create service account: #{inspect(errors)}")
                grpc_error!(:invalid_argument, "Failed to create service account")
            end
        end
      end
    )
  end

  @spec list(ServiceAccountPB.ListRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.ListResponse.t()
  def list(
        %ServiceAccountPB.ListRequest{
          org_id: org_id,
          page_size: page_size,
          page_token: page_token
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.list",
      %{org_id: org_id, page_size: page_size, page_token: page_token},
      fn ->
        validate_uuid!(org_id)

        effective_page_size = if page_size > 0 and page_size <= 100, do: page_size, else: 20
        effective_page_token = if page_token == "", do: nil, else: page_token

        case ServiceAccount.find_by_org(org_id, effective_page_size, effective_page_token) do
          {:ok, %{service_accounts: service_accounts, next_page_token: next_page_token}} ->
            %ServiceAccountPB.ListResponse{
              service_accounts: Enum.map(service_accounts, &map_service_account/1),
              next_page_token: next_page_token || ""
            }

          {:error, reason} ->
            if reason == :invalid_org_id,
              do: grpc_error!(:invalid_argument, "Invalid organization ID")

            Logger.error("Failed to list service accounts for org #{org_id}: #{inspect(reason)}")
            grpc_error!(:internal, "Failed to list service accounts")
        end
      end
    )
  end

  @spec describe(ServiceAccountPB.DescribeRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.DescribeResponse.t()
  def describe(
        %ServiceAccountPB.DescribeRequest{
          service_account_id: service_account_id,
          org_id: org_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.describe",
      %{service_account_id: service_account_id, org_id: org_id},
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)

        case ServiceAccount.find(service_account_id, org_id) do
          {:ok, service_account} ->
            %ServiceAccountPB.DescribeResponse{
              service_account: map_service_account(service_account)
            }

          {:error, reason} ->
            if reason == :not_found,
              do: grpc_error!(:not_found, "Service account #{service_account_id} not found")

            Logger.error(
              "Failed to describe service account #{service_account_id}: #{inspect(reason)}"
            )

            grpc_error!(:internal, "Failed to describe service account")
        end
      end
    )
  end

  @spec describe_many(ServiceAccountPB.DescribeManyRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.DescribeManyResponse.t()
  def describe_many(
        %ServiceAccountPB.DescribeManyRequest{sa_ids: sa_ids, org_id: org_id},
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.describe_many",
      %{sa_ids: sa_ids, count: length(sa_ids), org_id: org_id},
      fn ->
        # Validate all UUIDs
        Enum.each(sa_ids, &validate_uuid!/1)
        validate_uuid!(org_id)

        case ServiceAccount.find_many(sa_ids, org_id) do
          {:ok, service_accounts} ->
            %ServiceAccountPB.DescribeManyResponse{
              service_accounts: Enum.map(service_accounts, &map_service_account/1)
            }

          {:error, reason} ->
            Logger.error("Failed to describe many service accounts: #{inspect(reason)}")
            grpc_error!(:internal, "Failed to describe service accounts")
        end
      end
    )
  end

  @spec update(ServiceAccountPB.UpdateRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.UpdateResponse.t()
  def update(
        %ServiceAccountPB.UpdateRequest{
          service_account_id: service_account_id,
          name: name,
          description: description,
          org_id: org_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.update",
      %{
        service_account_id: service_account_id,
        name: name,
        description: description,
        org_id: org_id
      },
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)

        if String.trim(name) == "" do
          grpc_error!(:invalid_argument, "Service account name cannot be empty")
        end

        params = %{
          name: String.trim(name),
          description: String.trim(description || "")
        }

        case Guard.ServiceAccount.Actions.update(service_account_id, org_id, params) do
          {:ok, service_account} ->
            %ServiceAccountPB.UpdateResponse{
              service_account: map_service_account(service_account)
            }

          {:error, :not_found} ->
            grpc_error!(:not_found, "Service account #{service_account_id} not found")

          {:error, errors} ->
            Logger.error(
              "Failed to update service account #{service_account_id}: #{inspect(errors)}"
            )

            grpc_error!(:invalid_argument, "Failed to update service account")
        end
      end
    )
  end

  @spec deactivate(ServiceAccountPB.DeactivateRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.DeactivateResponse.t()
  def deactivate(
        %ServiceAccountPB.DeactivateRequest{
          service_account_id: service_account_id,
          org_id: org_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.deactivate",
      %{service_account_id: service_account_id, org_id: org_id},
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)

        case Guard.ServiceAccount.Actions.deactivate(service_account_id, org_id) do
          {:ok, :deactivated} ->
            %ServiceAccountPB.DeactivateResponse{}

          {:error, :not_found} ->
            grpc_error!(:not_found, "Service account #{service_account_id} not found")

          {:error, reason} ->
            Logger.error(
              "Failed to deactivate service account #{service_account_id}: #{inspect(reason)}"
            )

            grpc_error!(:internal, "Failed to deactivate service account")
        end
      end
    )
  end

  @spec reactivate(ServiceAccountPB.ReactivateRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.ReactivateResponse.t()
  def reactivate(
        %ServiceAccountPB.ReactivateRequest{
          service_account_id: service_account_id,
          org_id: org_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.reactivate",
      %{service_account_id: service_account_id, org_id: org_id},
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)

        case Guard.ServiceAccount.Actions.reactivate(service_account_id, org_id) do
          {:ok, :reactivated} ->
            %ServiceAccountPB.ReactivateResponse{}

          {:error, :not_found} ->
            grpc_error!(:not_found, "Service account #{service_account_id} not found")

          {:error, reason} ->
            Logger.error(
              "Failed to reactivate service account #{service_account_id}: #{inspect(reason)}"
            )

            grpc_error!(:internal, "Failed to reactivate service account")
        end
      end
    )
  end

  @spec destroy(ServiceAccountPB.DestroyRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.DestroyResponse.t()
  def destroy(
        %ServiceAccountPB.DestroyRequest{service_account_id: service_account_id, org_id: org_id},
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.destroy",
      %{service_account_id: service_account_id, org_id: org_id},
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)

        case Guard.ServiceAccount.Actions.destroy(service_account_id, org_id) do
          {:ok, :destroyed} ->
            %ServiceAccountPB.DestroyResponse{}

          {:error, :not_found} ->
            grpc_error!(:not_found, "Service account #{service_account_id} not found")

          {:error, reason} ->
            Logger.error(
              "Failed to destroy service account #{service_account_id}: #{inspect(reason)}"
            )

            grpc_error!(:internal, "Failed to destroy service account")
        end
      end
    )
  end

  @spec regenerate_token(ServiceAccountPB.RegenerateTokenRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.RegenerateTokenResponse.t()
  def regenerate_token(
        %ServiceAccountPB.RegenerateTokenRequest{
          service_account_id: service_account_id,
          org_id: org_id,
          requester_id: requester_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.regenerate_token",
      %{service_account_id: service_account_id, org_id: org_id},
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)

        # A caller that names nobody is nobody, which is what an owner is then measured
        # against. The request is not refused over it, so the account keeps working.
        requester_id = requester_id || ""

        case Guard.ServiceAccount.Actions.regenerate_token(
               service_account_id,
               org_id,
               requester_id
             ) do
          {:ok, api_token} ->
            %ServiceAccountPB.RegenerateTokenResponse{api_token: api_token}

          {:error, :not_found} ->
            grpc_error!(:not_found, "Service account #{service_account_id} not found")

          {:error, reason} ->
            Logger.error(
              "Failed to regenerate token for service account #{service_account_id}: #{inspect(reason)}"
            )

            grpc_error!(:internal, "Failed to regenerate token")
        end
      end
    )
  end

  @spec set_owner(ServiceAccountPB.SetOwnerRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.SetOwnerResponse.t()
  def set_owner(
        %ServiceAccountPB.SetOwnerRequest{
          service_account_id: service_account_id,
          org_id: org_id,
          owner_id: owner_id,
          requester_id: requester_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.set_owner",
      %{service_account_id: service_account_id, org_id: org_id, owner_id: owner_id},
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)
        validate_uuid!(owner_id)
        validate_uuid!(requester_id)

        # A member takes an account on for themselves, since it is their own access it
        # borrows. The caller names who is asking, and a request that would hand the
        # account to somebody else is refused rather than left to each caller to check.
        if requester_id != owner_id do
          grpc_error!(
            :permission_denied,
            "A service account can only be taken on by the member making the request"
          )
        end

        case Guard.ServiceAccount.Actions.set_owner(service_account_id, org_id, owner_id) do
          {:ok, service_account} ->
            %ServiceAccountPB.SetOwnerResponse{
              service_account: map_service_account(service_account)
            }

          {:error, :not_found} ->
            grpc_error!(:not_found, "Service account #{service_account_id} not found")

          {:error, :invalid_owner} ->
            grpc_error!(
              :failed_precondition,
              "An owner has to be a member of the organization who is not a service account"
            )

          {:error, reason} ->
            Logger.error(
              "Failed to set owner of service account #{service_account_id}: #{inspect(reason)}"
            )

            grpc_error!(:internal, "Failed to set the owner")
        end
      end
    )
  end

  @spec release_owner(ServiceAccountPB.ReleaseOwnerRequest.t(), GRPC.Server.Stream.t()) ::
          ServiceAccountPB.ReleaseOwnerResponse.t()
  def release_owner(
        %ServiceAccountPB.ReleaseOwnerRequest{
          service_account_id: service_account_id,
          org_id: org_id,
          requester_id: requester_id
        },
        _stream
      ) do
    observe_and_log(
      "grpc.service_account.release_owner",
      %{service_account_id: service_account_id, org_id: org_id, requester_id: requester_id},
      fn ->
        validate_uuid!(service_account_id)
        validate_uuid!(org_id)
        validate_uuid!(requester_id)

        case Guard.ServiceAccount.Actions.release_owner(
               service_account_id,
               org_id,
               requester_id
             ) do
          {:ok, service_account} ->
            %ServiceAccountPB.ReleaseOwnerResponse{
              service_account: map_service_account(service_account)
            }

          {:error, :not_found} ->
            grpc_error!(:not_found, "Service account #{service_account_id} not found")

          {:error, :not_the_owner} ->
            grpc_error!(:failed_precondition, "Only the owner can give up ownership")

          {:error, reason} ->
            Logger.error(
              "Failed to release service account #{service_account_id}: #{inspect(reason)}"
            )

            grpc_error!(:internal, "Failed to give up ownership")
        end
      end
    )
  end

  # Helper functions

  def map_service_account(service_account) do
    %ServiceAccountPB.ServiceAccount{
      id: service_account.id,
      name: service_account.name,
      description: service_account.description || "",
      org_id: service_account.org_id,
      creator_id: service_account.creator_id || "",
      created_at: grpc_timestamp(service_account.created_at),
      updated_at: grpc_timestamp(service_account.updated_at),
      deactivated: service_account.deactivated || false,
      owner_id: Map.get(service_account, :owner_id) || "",
      owner_active: Map.get(service_account, :owner_active) || false
    }
  end

  defp grpc_timestamp(nil), do: nil

  defp grpc_timestamp(%DateTime{} = value) do
    unix_timestamp =
      value
      |> DateTime.to_unix(:second)

    %Timestamp{seconds: unix_timestamp}
  end

  defp grpc_timestamp(value) when is_number(value) do
    %Timestamp{seconds: value}
  end

  defp grpc_timestamp(_), do: nil
end
