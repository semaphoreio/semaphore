defmodule Badges.GrpcChannel do
  @moduledoc """
  A connection to another service for the time of one call. It is closed after the call,
  because it does not have to end together with the process that opened it.
  """

  def with_channel(endpoint, fun) do
    # A lost connection is not opened again. The call would not notice it, and wait for
    # an answer until its timeout.
    options = [adapter_opts: [retry: 0]]
    {:ok, channel} = GRPC.Stub.connect(Application.fetch_env!(:badges, endpoint), options)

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
