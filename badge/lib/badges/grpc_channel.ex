defmodule Badges.GrpcChannel do
  @moduledoc """
  A connection to another service for the time of one call. It is closed after the call,
  because it does not have to end together with the process that opened it.

  `GRPC.Stub.connect/2` is for connections that live long: opening and closing one costs
  time in every process of the VM. So the adapter opens these.
  """

  alias GRPC.Client.Adapters.Gun

  def with_channel(endpoint, fun) do
    # A lost connection is not opened again. The call would not notice it, and wait for
    # an answer until its timeout.
    {:ok, channel} = endpoint |> channel() |> Gun.connect(retry: 0)

    try do
      fun.(channel)
    after
      Gun.disconnect(channel)
    end
  end

  defp channel(endpoint) do
    [host, port] = :badges |> Application.fetch_env!(endpoint) |> String.split(":")

    %GRPC.Channel{host: host, port: String.to_integer(port), scheme: "http", adapter: Gun}
  end
end
