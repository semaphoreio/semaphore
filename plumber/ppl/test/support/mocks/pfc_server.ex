defmodule Test.Support.Mocks.PFCServer do
  use GRPC.Server, service: InternalApi.PreFlightChecksHub.PreFlightChecksService.Service, codecs: [Plumber.Grpc.Messages]
  alias InternalApi.PreFlightChecksHub.DescribeResponse

  def describe(_request, _stream) do
    %{status: %{code: :NOT_FOUND}}
    |> Plumber.Proto.deep_new!(DescribeResponse)
  end
end
