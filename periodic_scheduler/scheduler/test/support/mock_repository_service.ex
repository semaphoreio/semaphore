defmodule Test.MockRepositoryService do
  @moduledoc """
  Mocks ProjectService GRPC server.
  """

  use GRPC.Server, service: InternalApi.Repository.RepositoryService.Service
  alias InternalApi.Repository, as: API
  alias Scheduler.Utils.ProtoMessage

  def describe_revision(_request, _stream) do
    response_type = Application.get_env(:scheduler, :mock_repository_service_response)
    respond(response_type)
  end

  defp respond("ok") do
    ProtoMessage.build!(%{commit: commit_for_response()}, API.DescribeRevisionResponse)
  end

  defp respond("not_found") do
    raise GRPC.RPCError, status: GRPC.Status.not_found(), message: "Not found"
  end

  defp respond("failed_precondition") do
    raise GRPC.RPCError, status: GRPC.Status.failed_precondition(), message: "Failed precondition"
  end

  defp respond("unavailable") do
    raise GRPC.RPCError,
      status: GRPC.Status.unavailable(),
      message: "GitHub API temporarily unavailable"
  end

  defp respond("timeout") do
    :timer.sleep(13_000)

    ProtoMessage.build!(%{commit: commit_for_response()}, API.DescribeRevisionResponse)
  end

  defp commit_for_response do
    %{sha: "1234566", msg: "commit message"}
  end
end
