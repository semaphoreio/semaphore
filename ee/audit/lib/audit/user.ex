defmodule Audit.User do
  def name(user_id) do
    alias InternalApi.User.DescribeRequest
    alias InternalApi.User.UserService.Stub

    endpoint = Application.get_env(:audit, :user_grpc_endpoint)
    req = %DescribeRequest{user_id: user_id}

    {:ok, res} =
      Audit.Grpc.Connection.with_channel(endpoint, fn channel ->
        Stub.describe(channel, req, timeout: 30_000)
      end)

    if res.status.code == :OK do
      {:ok, res.name}
    else
      {:error, "Failed to find the user"}
    end
  end
end
