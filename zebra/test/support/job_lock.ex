defmodule Support.JobLock do
  import ExUnit.Assertions

  alias Zebra.LegacyRepo, as: Repo
  alias Zebra.Models.Job

  # Locks the job row in another connection, finishes the job there and keeps
  # the lock for a while before committing. Returns the task to await.
  def finish_elsewhere(job_id, result, params \\ %{}) do
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          {:ok, job} = Job.find_for_update(job_id)
          send(parent, :locked)
          {:ok, _} = Job.finish(job, result, params)
          Process.sleep(500)
        end)
      end)

    assert_receive :locked, 5_000
    holder
  end
end
