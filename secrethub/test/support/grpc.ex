defmodule Support.Grpc do
  @moduledoc """
  Connects a test to the gRPC server of this service.
  """

  def connect(endpoint \\ "localhost:50051", opts \\ []) do
    GRPC.Stub.connect(endpoint, [adapter: GRPC.Client.Adapters.Mint] ++ opts)
  end
end
