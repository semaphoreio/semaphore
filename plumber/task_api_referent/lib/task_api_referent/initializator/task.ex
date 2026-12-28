defmodule TaskApiReferent.Initializator.Task do
  @moduledoc """
  Initializes Task in Task Agent
  """

  alias TaskApiReferent.Service
  alias TaskApiReferent.Initializator, as: Init

  # Initialization of whole Task Struct
  def init(params, task_id) do
    {:ok, jobs_ids} = params |> Map.get(:jobs) |> Init.Job.init_jobs()
    Service.Task.set(task_id, form_task_state(params, task_id, jobs_ids))
    {:ok, jobs_ids}
  end

  defp form_task_state(params, task_id, jobs_ids) do
    %{
      id: task_id,
      request_token: params.request_token,
      ppl_id: params.ppl_id,
      wf_id: params.wf_id,
      state: :RUNNING,
      result: :FAILED,
      jobs: jobs_ids
    }
  end
end
