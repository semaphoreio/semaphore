defmodule Rbac.Api.User do
  alias InternalApi.User.UserService.Stub
  alias InternalApi.User.{DescribeRequest, DescribeManyRequest, SearchUsersRequest}

  @timeout 30_000

  def get(user_id) do
    req = %DescribeRequest{user_id: user_id}

    case call(:describe, req) do
      {:ok, res} when res.status.code == :OK -> {:ok, res}
      _ -> {:error, "Failed to find the user #{user_id}"}
    end
  end

  def get_many(user_ids) do
    req = %DescribeManyRequest{user_ids: user_ids}

    case call(:describe_many, req) do
      {:ok, res} -> {:ok, res}
      _ -> {:error, "Failed to find the users #{inspect(user_ids)}"}
    end
  end

  @search_users_limit 50
  def search(query) do
    req = %SearchUsersRequest{query: query, limit: @search_users_limit}

    case call(:search_users, req) do
      {:ok, res} -> {:ok, res}
      _ -> {:error, "Failed to search for users with query #{query}"}
    end
  end

  defp call(method, req) do
    endpoint = Application.get_env(:rbac, :user_api_grpc_endpoint)

    {:ok, result} =
      Rbac.GrpcConnection.with_channel(endpoint, fn channel ->
        {:ok, apply(Stub, method, [channel, req, [timeout: @timeout]])}
      end)

    result
  end
end
