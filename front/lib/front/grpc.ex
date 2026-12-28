defmodule Front.Grpc do
  @moduledoc """
  Opens the connections to the other services.
  """

  @doc "Returns the channel for the calls to the service at the address (`host:port`)."
  def connect(endpoint), do: GRPC.Stub.connect(endpoint)

  @doc "Closes the connection. Needed only where a process goes on for long after its calls."
  def disconnect(channel), do: GRPC.Stub.disconnect(channel)
end
