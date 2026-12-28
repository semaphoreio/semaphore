defmodule Front.Grpc do
  @moduledoc """
  Opens the connections to the other services.
  """

  @doc "Returns the channel for the calls to the service at the address (`host:port`)."
  def connect(endpoint), do: GRPC.Stub.connect(endpoint)
end
