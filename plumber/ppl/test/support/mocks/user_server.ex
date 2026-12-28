defmodule Test.Support.Mocks.UserServer do
  use GRPC.Server, service: InternalApi.User.UserService.Service, codecs: [Plumber.Grpc.Messages]
  alias InternalApi.User.DescribeResponse

  def describe(_request, _stream) do
    %{status: %{code: :OK}, github_login: "github_login"}
    |> Plumber.Proto.deep_new!(DescribeResponse)
  end
end
