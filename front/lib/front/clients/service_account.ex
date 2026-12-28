defmodule Front.Clients.ServiceAccount do
  require Logger

  alias InternalApi.ServiceAccount.{
    CreateRequest,
    DestroyRequest,
    DescribeRequest,
    DescribeManyRequest,
    ListRequest,
    RegenerateTokenRequest,
    ReleaseOwnerRequest,
    SetOwnerRequest,
    UpdateRequest
  }

  @behaviour Front.ServiceAccount.Behaviour

  @impl Front.ServiceAccount.Behaviour
  def create(org_id, name, description, creator_id) do
    %CreateRequest{
      org_id: org_id,
      name: name,
      description: description,
      creator_id: creator_id
    }
    |> grpc_call(:create)
    |> case do
      {:ok, result} ->
        {:ok, {result.service_account, result.api_token}}

      err ->
        Logger.error("Error creating service account for org #{org_id}: #{inspect(err)}")
        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def list(org_id, page_size, page_token) do
    %ListRequest{
      org_id: org_id,
      page_size: page_size,
      page_token: page_token || ""
    }
    |> grpc_call(:list)
    |> case do
      {:ok, result} ->
        next_page_token = if result.next_page_token == "", do: nil, else: result.next_page_token
        {:ok, {result.service_accounts, next_page_token}}

      err ->
        Logger.error("Error listing service accounts for org #{org_id}: #{inspect(err)}")
        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def describe(service_account_id, org_id) do
    %DescribeRequest{
      service_account_id: service_account_id,
      org_id: org_id
    }
    |> grpc_call(:describe)
    |> case do
      {:ok, response} ->
        {:ok, response.service_account}

      err ->
        Logger.error("Error describing service account #{service_account_id}: #{inspect(err)}")
        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def describe_many(service_account_ids, org_id) do
    %DescribeManyRequest{
      sa_ids: service_account_ids,
      org_id: org_id
    }
    |> grpc_call(:describe_many)
    |> case do
      {:ok, response} ->
        {:ok, response.service_accounts}

      err ->
        Logger.error("Error describing multiple service accounts: #{inspect(err)}")
        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def update(service_account_id, org_id, name, description) do
    %UpdateRequest{
      service_account_id: service_account_id,
      name: name,
      description: description,
      org_id: org_id
    }
    |> grpc_call(:update)
    |> case do
      {:ok, response} ->
        {:ok, response.service_account}

      err ->
        Logger.error("Error updating service account #{service_account_id}: #{inspect(err)}")
        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def delete(service_account_id, org_id) do
    %DestroyRequest{
      service_account_id: service_account_id,
      org_id: org_id
    }
    |> grpc_call(:destroy)
    |> case do
      {:ok, _result} ->
        :ok

      err ->
        Logger.error("Error deleting service account #{service_account_id}: #{inspect(err)}")
        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def regenerate_token(service_account_id, org_id, requester_id) do
    %RegenerateTokenRequest{
      service_account_id: service_account_id,
      org_id: org_id,
      # The new token is held by whoever asked for it, so guard needs to know who that
      # is before it lets the account keep using its owner's access.
      requester_id: requester_id
    }
    |> grpc_call(:regenerate_token)
    |> case do
      {:ok, result} ->
        {:ok, result.api_token}

      err ->
        Logger.error(
          "Error regenerating token for service account #{service_account_id}: #{inspect(err)}"
        )

        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def set_owner(service_account_id, org_id, owner_id) do
    %SetOwnerRequest{
      service_account_id: service_account_id,
      org_id: org_id,
      owner_id: owner_id,
      # The session user takes the account on for themselves, and guard holds them to it.
      requester_id: owner_id
    }
    |> grpc_call(:set_owner)
    |> case do
      {:ok, response} ->
        {:ok, response.service_account}

      err ->
        Logger.error(
          "Error setting owner of service account #{service_account_id}: #{inspect(err)}"
        )

        handle_error(err)
    end
  end

  @impl Front.ServiceAccount.Behaviour
  def release_owner(service_account_id, org_id, requester_id) do
    %ReleaseOwnerRequest{
      service_account_id: service_account_id,
      org_id: org_id,
      requester_id: requester_id
    }
    |> grpc_call(:release_owner)
    |> case do
      {:ok, response} ->
        {:ok, response.service_account}

      err ->
        Logger.error("Error releasing service account #{service_account_id}: #{inspect(err)}")

        handle_error(err)
    end
  end

  defp grpc_call(request, action) do
    Watchman.benchmark("service_account.#{action}.duration", fn ->
      channel()
      |> call_grpc(
        InternalApi.ServiceAccount.ServiceAccountService.Stub,
        action,
        request,
        metadata(),
        timeout()
      )
      |> tap(fn
        {:ok, _} -> Watchman.increment("service_account.#{action}.success")
        {:error, _} -> Watchman.increment("service_account.#{action}.failure")
      end)
    end)
  end

  defp call_grpc(error = {:error, err}, _, _, _, _, _) do
    Logger.error("""
    Unexpected error when connecting to ServiceAccount: #{inspect(err)}
    """)

    error
  end

  defp call_grpc({:ok, channel}, module, function_name, request, metadata, timeout) do
    apply(module, function_name, [channel, request, [metadata: metadata, timeout: timeout]])
  end

  defp channel do
    Application.fetch_env!(:front, :service_account_grpc_endpoint)
    |> Front.Grpc.connect()
  end

  defp timeout do
    15_000
  end

  defp metadata do
    nil
  end

  defp handle_error({:error, %GRPC.RPCError{status: status, message: message}}) do
    if status == GRPC.Status.internal() do
      {:error, "Unknown error, if this persists, please contact support."}
    else
      {:error, message}
    end
  end

  defp handle_error({:error, _}) do
    {:error, "Unknown error, if this persists, please contact support."}
  end
end
