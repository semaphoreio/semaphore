defmodule Support.Grpc do
  @doc "Connects to the server of the service under test. The connection lasts for many calls."
  def connect(opts \\ []),
    do: GRPC.Stub.connect("localhost:50051", Keyword.put(opts, :adapter, GRPC.Client.Adapters.Mint))
end
