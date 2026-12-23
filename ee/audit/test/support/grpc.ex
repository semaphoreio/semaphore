defmodule Support.Grpc do
  @moduledoc "The connection of the tests to the API."

  def connect(opts \\ []), do: GRPC.Stub.connect("localhost:50051", opts)
end
