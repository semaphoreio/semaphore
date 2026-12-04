defmodule Zebra.Workers.AgentLostWorkerTest do
  use Zebra.DataCase

  alias InternalApi.HostedAgentEvents.AgentLost
  alias InternalApi.HostedAgentEvents.AgentLost.Reason
  alias Zebra.Models.Job
  alias Zebra.Workers.AgentLostWorker, as: W
  alias Zebra.Workers.JobFinishedCallbackWorker

  @agent_id Ecto.UUID.generate()

  @preempted "The machine running this job was stopped by the infrastructure provider."
  @terminated "The machine running this job was terminated."
  @lost "The machine running this job was lost."
  @preempted_again "The machine running this job was stopped by the infrastructure provider, " <>
                     "also after the job was started again."

  setup do
    previous = Application.get_env(:zebra, :agent_lost_max_retries)
    Application.delete_env(:zebra, :agent_lost_max_retries)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:zebra, :agent_lost_max_retries),
        else: Application.put_env(:zebra, :agent_lost_max_retries, previous)
    end)

    :ok
  end

  defp max_retries(n), do: Application.put_env(:zebra, :agent_lost_max_retries, n)

  defp message(job_id, reason, agent_id \\ @agent_id, at \\ 1) do
    AgentLost.new(
      agent_id: agent_id,
      job_id: job_id,
      reason: if(is_atom(reason), do: Reason.value(reason), else: reason),
      at: Google.Protobuf.Timestamp.new(seconds: at),
      agent_type: "e1-standard-2"
    )
    |> AgentLost.encode()
  end

  defp started_job(params \\ %{}) do
    {:ok, job} =
      Support.Factories.Job.create(
        :started,
        Map.merge(%{agent_id: @agent_id, agent_provider: "secondary"}, params)
      )

    job
  end

  describe ".handle_message" do
    test "a preempted machine fails the running job with its reason when retries are off" do
      max_retries(0)
      job = started_job()

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))

      {:ok, job} = Job.find(job.id)
      assert Job.finished?(job)
      assert Job.failed?(job)
      refute is_nil(job.finished_at)
      assert job.failure_reason == @preempted
    end

    test "a terminated machine fails the running job with its reason" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, :MACHINE_TERMINATED))

      {:ok, job} = Job.find(job.id)
      assert Job.failed?(job)
      assert job.failure_reason == @terminated
    end

    test "a missing machine or an unknown reason fails the job as lost" do
      for reason <- [:MACHINE_MISSING, :REASON_UNSPECIFIED, 42] do
        job = started_job()

        assert :ok = W.handle_message(message(job.id, reason))

        {:ok, job} = Job.find(job.id)
        assert Job.failed?(job)
        assert job.failure_reason == @lost
      end
    end

    test "a job that got its agent but did not record it yet is failed" do
      {:ok, job} = Support.Factories.Job.create(:scheduled)
      assert is_nil(job.agent_id)
      assert is_nil(job.agent_provider)

      assert :ok = W.handle_message(message(job.id, :MACHINE_TERMINATED))

      {:ok, job} = Job.find(job.id)
      assert Job.finished?(job)
      assert Job.failed?(job)
    end

    test "a redelivered message leaves the failed job as it is" do
      max_retries(0)
      job = started_job()

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))
      {:ok, failed} = Job.find(job.id)

      assert :ok = W.handle_message(message(job.id, :MACHINE_MISSING))
      {:ok, again} = Job.find(job.id)

      assert again.failure_reason == failed.failure_reason
      assert again.finished_at == failed.finished_at
    end

    test "a job that already finished keeps its result" do
      {:ok, job} =
        Support.Factories.Job.create(:finished, %{
          result: "passed",
          agent_id: @agent_id,
          agent_provider: "secondary"
        })

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))

      {:ok, job} = Job.find(job.id)
      assert Job.passed?(job)
      assert is_nil(job.failure_reason)
    end

    test "a job on another agent is left running" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, :PREEMPTED, Ecto.UUID.generate()))

      {:ok, job} = Job.find(job.id)
      assert Job.started?(job)
      assert is_nil(job.result)
    end

    test "a job whose agent is from the default provider is left running" do
      for provider <- [nil, "", "other"] do
        job = started_job(%{agent_provider: provider})

        assert :ok = W.handle_message(message(job.id, :MACHINE_TERMINATED))

        {:ok, job} = Job.find(job.id)
        assert Job.started?(job)
        assert is_nil(job.result)
      end
    end

    test "a self-hosted job is left running" do
      job = started_job(%{machine_type: "s1-local"})

      assert :ok = W.handle_message(message(job.id, :MACHINE_TERMINATED))

      {:ok, job} = Job.find(job.id)
      assert Job.started?(job)
    end

    test "a message that still carries the removed field 5 is decoded" do
      job = started_job()
      legacy_field = "machine-1"

      raw =
        message(job.id, :MACHINE_TERMINATED) <>
          <<42, byte_size(legacy_field)>> <> legacy_field

      assert :ok = W.handle_message(raw)

      {:ok, job} = Job.find(job.id)
      assert Job.failed?(job)
      assert job.failure_reason == @terminated
    end

    test "an unknown or malformed job id is dropped" do
      assert :ok = W.handle_message(message(Ecto.UUID.generate(), :PREEMPTED))
      assert :ok = W.handle_message(message("not-a-uuid", :PREEMPTED))
      assert :ok = W.handle_message(message("", :PREEMPTED))
    end
  end

  describe "retry on preemption" do
    test "a preempted machine puts the running job back to pending under the same id" do
      job = started_job(%{agent_name: "a-1", agent_ip_address: "10.0.0.1", agent_ctrl_port: 8000})

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))

      {:ok, again} = Job.find(job.id)
      assert again.id == job.id
      assert Job.pending?(again)
      assert again.agent_lost_retries == 1
      assert is_nil(again.result)
      assert is_nil(again.failure_reason)
      assert is_nil(again.finished_at)
      assert is_nil(again.started_at)
      assert is_nil(again.scheduled_at)
      assert is_nil(again.enqueued_at)
      assert is_nil(again.request)
      assert is_nil(again.agent_id)
      assert is_nil(again.agent_ip_address)
      assert is_nil(again.agent_ctrl_port)
      assert is_nil(again.agent_auth_token)
      assert is_nil(again.agent_provider)
      assert is_nil(again.private_ssh_key)
      assert again.spec == job.spec
      assert again.build_id == job.build_id
    end

    test "a job that got its agent but did not record it yet is put back to pending" do
      for state <- [:scheduled, :"waiting-for-agent"] do
        {:ok, job} = Support.Factories.Job.create(state, %{machine_type: "e1-standard-2"})

        assert :ok = W.handle_message(message(job.id, :PREEMPTED))

        {:ok, job} = Job.find(job.id)
        assert Job.pending?(job)
        assert job.agent_lost_retries == 1
      end
    end

    test "a job preempted again after its retries is failed and says it ran again" do
      job = started_job(%{agent_lost_retries: 1})

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))

      {:ok, job} = Job.find(job.id)
      assert Job.failed?(job)
      assert job.failure_reason == @preempted_again
      assert job.agent_lost_retries == 1
    end

    test "the retry limit is configurable" do
      max_retries(2)
      job = started_job(%{agent_lost_retries: 1})

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))

      {:ok, job} = Job.find(job.id)
      assert Job.pending?(job)
      assert job.agent_lost_retries == 2
    end

    test "a terminated or missing machine is not retried" do
      for reason <- [:MACHINE_TERMINATED, :MACHINE_MISSING, :REASON_UNSPECIFIED] do
        job = started_job()

        assert :ok = W.handle_message(message(job.id, reason))

        {:ok, job} = Job.find(job.id)
        assert Job.failed?(job)
        assert is_nil(job.agent_lost_retries)
      end
    end

    test "a job that targets a deployment is failed, not run again" do
      job = started_job(%{deployment_target_id: Ecto.UUID.generate()})

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))

      {:ok, job} = Job.find(job.id)
      assert Job.failed?(job)
      assert job.failure_reason == @preempted
    end

    test "a job someone asked to stop is failed, not run again" do
      job = started_job()
      {:ok, _} = Zebra.Models.JobStopRequest.create(job.build_id, job.id)

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))

      {:ok, job} = Job.find(job.id)
      assert Job.failed?(job)
      assert job.failure_reason == @preempted
    end

    test "a redelivered loss of the requeued attempt leaves the job pending" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, :PREEMPTED))
      assert :ok = W.handle_message(message(job.id, :PREEMPTED))
      assert :ok = W.handle_message(message(job.id, :MACHINE_TERMINATED))

      {:ok, job} = Job.find(job.id)
      assert Job.pending?(job)
      assert job.agent_lost_retries == 1
    end

    test "pending and enqueued jobs have no agent to lose" do
      for state <- [:pending, :enqueued] do
        {:ok, job} = Support.Factories.Job.create(state)

        assert :ok = W.handle_message(message(job.id, :MACHINE_TERMINATED))

        {:ok, again} = Job.find(job.id)
        assert again.aasm_state == job.aasm_state
        assert is_nil(again.result)
      end
    end

    test "a loss from before the job was scheduled again is ignored" do
      scheduled_at = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, job} =
        Support.Factories.Job.create(:scheduled, %{
          agent_lost_retries: 1,
          scheduled_at: scheduled_at
        })

      earlier = DateTime.to_unix(scheduled_at) - 30

      assert :ok = W.handle_message(message(job.id, :PREEMPTED, @agent_id, earlier))

      {:ok, job} = Job.find(job.id)
      assert Job.scheduled?(job)
      assert is_nil(job.result)
    end

    test "a loss after the job was scheduled again is handled" do
      scheduled_at = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, job} =
        Support.Factories.Job.create(:scheduled, %{
          agent_lost_retries: 1,
          scheduled_at: scheduled_at
        })

      later = DateTime.to_unix(scheduled_at) + 5

      assert :ok = W.handle_message(message(job.id, :PREEMPTED, @agent_id, later))

      {:ok, job} = Job.find(job.id)
      assert Job.failed?(job)
      assert job.failure_reason == @preempted_again
    end
  end

  describe "concurrent finishes" do
    test "a job that finishes while the loss is processed keeps its result" do
      job = started_job()

      holder = Support.JobLock.finish_elsewhere(job.id, "passed", %{})

      assert :ok = W.handle_message(message(job.id, :MACHINE_TERMINATED))
      assert {:ok, _} = Task.await(holder)

      {:ok, job} = Job.find(job.id)
      assert Job.passed?(job)
      assert is_nil(job.failure_reason)
    end

    test "a finished callback that arrives while the loss is processed does not overwrite it" do
      job = started_job()

      holder = Support.JobLock.finish_elsewhere(job.id, "failed", %{failure_reason: @terminated})

      payload = Poison.encode!(%{"result" => "passed"})
      callback = Poison.encode!(%{"job_hash_id" => job.id, "payload" => payload})

      JobFinishedCallbackWorker.handle_message(callback)
      assert {:ok, _} = Task.await(holder)

      {:ok, job} = Job.find(job.id)
      assert Job.failed?(job)
      assert job.failure_reason == @terminated
    end
  end
end
