defmodule Support.Grpc do
  @doc "Connects to the server of the service under test."
  def connect, do: GRPC.Stub.connect("localhost:50051")
end
