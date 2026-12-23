defmodule Badges.Models.Pipeline do
  defstruct [:id, :state, :result, :reason]

  import Badges.GrpcChannel, only: [with_channel: 2]

  def find(project_id, branch, pipeline_file) do
    Watchman.benchmark("fetch_pipeline.duration", fn ->
      req = %InternalApi.Plumber.ListKeysetRequest{
        page_size: 1,
        project_id: project_id,
        yml_file_path: pipeline_file,
        label: branch,
        git_ref_types: [InternalApi.Plumber.GitRefType.value(:BRANCH)]
      }

      case list(req) do
        {:ok, res} -> construct(res.pipelines)
        _ -> nil
      end
    end)
  end

  # Text in a request has to be UTF-8, so other names can't belong to a pipeline.
  defp list(req) do
    if String.valid?(req.label) do
      with_channel(:plumber_grpc_endpoint, fn channel ->
        InternalApi.Plumber.PipelineService.Stub.list_keyset(channel, req, options())
      end)
    else
      {:error, :invalid_label}
    end
  end

  defp construct(pipelines) when not is_list(pipelines) or pipelines == [], do: nil

  defp construct([pipeline | _]) do
    %__MODULE__{
      id: pipeline.ppl_id,
      state: pipeline.state,
      result: pipeline.result,
      reason: pipeline.result_reason
    }
  end

  defp options do
    [timeout: 30_000]
  end
end
