defmodule Support.Grpc do
  @moduledoc "The connection of the tests to the API."

  def connect, do: GRPC.Stub.connect("localhost:50051", adapter: GRPC.Client.Adapters.Mint)
end
