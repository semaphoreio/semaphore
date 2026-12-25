defmodule PipelinesAPI.Grpc.Connection do
  @moduledoc """
  Opens the connection for a call to another service. Every call uses one of its own.
  """

  alias PipelinesAPI.Grpc.Messages

  def connect(endpoint), do: GRPC.Stub.connect(endpoint, interceptors: [{Messages, []}])
end
