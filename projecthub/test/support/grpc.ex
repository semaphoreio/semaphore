defmodule Support.Grpc do
  @doc "Connects to the server of the service under test."
  def connect(opts \\ []), do: GRPC.Stub.connect("localhost:50051", opts)
end
