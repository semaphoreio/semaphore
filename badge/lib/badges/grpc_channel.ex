defmodule Badges.GrpcChannel do
  @moduledoc """
  A connection to another service for the time of one call. It is closed after the call,
  because it does not have to end together with the process that opened it.
  """

  def with_channel(endpoint, fun) do
    {:ok, channel} = GRPC.Stub.connect(Application.fetch_env!(:badges, endpoint))

    try do
      fun.(channel)
    after
      disconnect(channel)
    end
  end

  # A connection that is already gone counts as closed.
  defp disconnect(channel) do
    GRPC.Stub.disconnect(channel)
  catch
    _kind, _reason -> :ok
  end
end
