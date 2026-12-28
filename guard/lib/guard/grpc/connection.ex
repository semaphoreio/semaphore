defmodule Guard.Grpc.Connection do
  @moduledoc """
  Opens the connection for calls to another service. It ends with the process that opened it.
  """

  defdelegate connect(endpoint), to: GRPC.Stub
  defdelegate disconnect(channel), to: GRPC.Stub
end
