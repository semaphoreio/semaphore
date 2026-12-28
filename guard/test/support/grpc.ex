defmodule Support.Grpc do
  @moduledoc """
  Connects a test to the gRPC server of this service.
  """

  def connect, do: Guard.Grpc.Connection.connect("localhost:50051")
end
