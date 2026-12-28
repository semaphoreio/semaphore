defmodule Test.Support.Mocks.PFCServer do
  use GRPC.Server, service: InternalApi.PreFlightChecksHub.PreFlightChecksService.Service
  alias Plumber.Proto
  alias InternalApi.PreFlightChecksHub.{DescribeRequest, DescribeResponse}

  def describe(_request, _stream) do
    %{status: %{code: :NOT_FOUND}}
    |> Plumber.Proto.deep_new!(DescribeResponse)
  end
end
