defmodule Support.Backend do
  @moduledoc """
  Project and pipeline services for tests. Tells the test about every call it gets,
  together with the bytes of the request.
  """

  alias InternalApi.Plumber.ListKeysetResponse
  alias InternalApi.Projecthub.DescribeResponse
  alias Support.Factories

  def stub_project(meta \\ [], spec \\ [public: true]) do
    respond_project(%DescribeResponse{
      metadata: Factories.response_meta(:OK),
      project: Factories.project(meta, spec)
    })
  end

  def stub_pipeline(params \\ []) do
    respond_pipeline(%ListKeysetResponse{pipelines: [Factories.pipeline(params)]})
  end

  def respond_project(response), do: stub(ProjectMock, :describe, response)
  def respond_pipeline(response), do: stub(PipelineMock, :list_keyset, response)

  def fail(ProjectMock, status), do: stub(ProjectMock, :describe, {:fail, status})
  def fail(PipelineMock, status), do: stub(PipelineMock, :list_keyset, {:fail, status})

  defp stub(mock, call, response) do
    test = self()

    GrpcMock.stub(mock, call, fn %module{} = request, _stream ->
      send(test, {call, request, module.encode(request)})

      case response do
        {:fail, status} -> raise GRPC.RPCError, status: status, message: "failed"
        response -> response
      end
    end)
  end
end
