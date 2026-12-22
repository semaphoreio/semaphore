defmodule Badges.Models.Project do
  defstruct [:id, :pipeline_file, :public]

  import Badges.GrpcChannel, only: [with_channel: 2]

  require Logger

  def find(name, org_id, metadata) do
    Watchman.benchmark("fetch_project.duration", fn ->
      req = %InternalApi.Projecthub.DescribeRequest{
        metadata: %InternalApi.Projecthub.RequestMeta{org_id: org_id},
        name: name
      }

      Logger.info("Metadata: #{inspect(metadata)}")

      {:ok, res} =
        with_channel(:projecthub_grpc_endpoint, fn channel ->
          InternalApi.Projecthub.ProjectService.Stub.describe(channel, req, options(metadata))
        end)

      case res.metadata.status.code do
        :OK -> construct(res.project)
        _ -> nil
      end
    end)
  end

  defp construct(project) do
    %__MODULE__{
      :id => project.metadata.id,
      :pipeline_file => project.spec.repository.pipeline_file,
      :public => project.spec.public
    }
  end

  defp options(tracing_headers) do
    [timeout: 30_000, metadata: tracing_headers]
  end
end
