defmodule Front.Grpc do
  @moduledoc """
  Opens the connections to the other services.
  """

  alias Front.Grpc.Connection

  @doc "Returns the channel for the calls to the service at the address (`host:port`)."
  def connect(endpoint), do: Connection.connect(endpoint)

  @doc "Closes the connection. Needed only where a process goes on for long after its calls."
  def disconnect(channel), do: Connection.disconnect(channel)
end
