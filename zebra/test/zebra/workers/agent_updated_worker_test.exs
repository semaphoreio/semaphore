defmodule Zebra.Workers.AgentUpdatedWorkerTest do
  use Zebra.DataCase

  alias InternalApi.Chmura.MQ.AgentUpdated.AgentUpdated
  alias Zebra.Models.Job
  alias Zebra.Workers.AgentUpdatedWorker, as: W
  alias Zebra.Workers.JobFinishedCallbackWorker

  @agent_id Ecto.UUID.generate()

  # The factory's started job runs on 1.2.3.4, ctrl port 443, ssh port 60000.
  @old {"1.2.3.4", 443, 60_000}

  defp message(job_id, opts \\ []) do
    AgentUpdated.new(
      agent_id: Keyword.get(opts, :agent_id, @agent_id),
      job_id: job_id,
      ip_address: Keyword.get(opts, :ip, "10.0.0.7"),
      ctrl_port: Keyword.get(opts, :ctrl_port, 8443),
      ssh_port: Keyword.get(opts, :ssh_port, 2222),
      at: Keyword.get(opts, :at, timestamp(1_700_000_000)),
      agent_type: "e1-standard-2"
    )
    |> AgentUpdated.encode()
  end

  defp timestamp(seconds, nanos \\ 0),
    do: Google.Protobuf.Timestamp.new(seconds: seconds, nanos: nanos)

  defp started_job(params \\ %{}) do
    {:ok, job} =
      Support.Factories.Job.create(
        :started,
        Map.merge(%{agent_id: @agent_id, agent_provider: "secondary"}, params)
      )

    job
  end

  defp address(job_id) do
    {:ok, job} = Job.find(job_id)
    {job.agent_ip_address, job.agent_ctrl_port, job.port}
  end

  describe ".handle_message" do
    test "a new address replaces the one every agent reader uses" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id))

      {:ok, updated} = Job.find(job.id)

      # Job stop and the public job API read these fields.
      assert updated.agent_ip_address == "10.0.0.7"
      assert updated.agent_ctrl_port == 8443
      assert updated.port == 2222
      assert updated.agent_address_updated_at == ~U[2023-11-14 22:13:20.000000Z]

      # The internal job API (Describe, used to fetch logs) reads the same row.
      described = Zebra.Apis.InternalJobApi.Serializer.serialize_job(updated)
      assert described.agent_host == "10.0.0.7"
      assert described.agent_ctrl_port == 8443

      # SSH debug reads the ip and the ssh port from the public job API.
      public = Zebra.Apis.PublicJobApi.Serializer.serialize(updated)
      assert public.status.agent.ip == "10.0.0.7"
      assert [%{name: "ssh", number: 2222}] = public.status.agent.ports
    end

    test "the job's state, agent and token are left as they are" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id))

      {:ok, updated} = Job.find(job.id)
      assert Job.started?(updated)
      assert is_nil(updated.result)
      assert updated.started_at == job.started_at
      assert updated.agent_id == job.agent_id
      assert updated.agent_name == job.agent_name
      assert updated.agent_auth_token == job.agent_auth_token
      assert updated.agent_provider == job.agent_provider
      assert updated.request == job.request
    end

    test "an IPv6 address is accepted" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, ip: "fd00::7"))

      assert address(job.id) == {"fd00::7", 8443, 2222}
    end

    test "a newer address replaces a previous update" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, at: timestamp(100)))
      assert :ok = W.handle_message(message(job.id, ip: "10.0.0.8", at: timestamp(100, 1_000)))

      assert address(job.id) == {"10.0.0.8", 8443, 2222}
    end

    test "an older address that arrives late is ignored" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, ip: "10.0.0.8", at: timestamp(200)))
      assert :ok = W.handle_message(message(job.id, ip: "10.0.0.7", at: timestamp(100)))

      assert address(job.id) == {"10.0.0.8", 8443, 2222}
    end

    test "a redelivered message is a no-op" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id))
      {:ok, first} = Job.find(job.id)

      assert :ok = W.handle_message(message(job.id, ip: "10.0.0.9"))
      {:ok, again} = Job.find(job.id)

      assert again.agent_ip_address == first.agent_ip_address
      assert again.agent_address_updated_at == first.agent_address_updated_at
    end

    test "a finished job keeps its address and result" do
      {:ok, job} =
        Support.Factories.Job.create(:finished, %{
          result: "passed",
          agent_id: @agent_id,
          agent_provider: "secondary",
          agent_ip_address: "1.2.3.4"
        })

      assert :ok = W.handle_message(message(job.id))

      {:ok, job} = Job.find(job.id)
      assert Job.passed?(job)
      assert job.agent_ip_address == "1.2.3.4"
      assert is_nil(job.agent_address_updated_at)
    end

    test "a job on another agent is left as it is" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, agent_id: Ecto.UUID.generate()))

      assert address(job.id) == @old
    end

    test "a job whose agent is from the default provider is left as it is" do
      for provider <- [nil, "", "other"] do
        job = started_job(%{agent_provider: provider})

        assert :ok = W.handle_message(message(job.id))

        assert address(job.id) == @old
      end
    end

    test "a self-hosted job is left as it is" do
      job = started_job(%{machine_type: "s1-local"})

      assert :ok = W.handle_message(message(job.id))

      assert address(job.id) == @old
    end

    test "a job without a recorded agent is left as it is" do
      {:ok, job} = Support.Factories.Job.create(:scheduled)

      assert :ok = W.handle_message(message(job.id))

      {:ok, job} = Job.find(job.id)
      assert job.aasm_state == Job.state_scheduled()
      assert is_nil(job.agent_ip_address)
      assert is_nil(job.agent_address_updated_at)
    end

    test "an unknown or malformed job id is dropped" do
      assert :ok = W.handle_message(message(Ecto.UUID.generate()))
      assert :ok = W.handle_message(message("not-a-uuid"))
      assert :ok = W.handle_message(message(""))
    end

    test "a message without a usable address or timestamp is dropped" do
      job = started_job()

      for opts <- [
            [agent_id: ""],
            [ip: ""],
            [ip: "not-an-ip"],
            [ip: "10.0.0.7/24"],
            [ip: "10.0.0.7:22"],
            [ctrl_port: 0],
            [ctrl_port: -1],
            [ctrl_port: 70_000],
            [ssh_port: 0],
            [at: nil],
            [at: timestamp(0)]
          ] do
        assert :ok = W.handle_message(message(job.id, opts)), "for #{inspect(opts)}"
        assert address(job.id) == @old, "for #{inspect(opts)}"
      end
    end

    test "an undecodable payload is dropped" do
      assert :ok = W.handle_message(<<255, 255, 255>>)
    end
  end

  describe "concurrent finishes" do
    test "a job that finishes while the update is processed keeps its result and address" do
      job = started_job()

      holder = Support.JobLock.finish_elsewhere(job.id, "passed")

      assert :ok = W.handle_message(message(job.id))
      assert {:ok, _} = Task.await(holder)

      {:ok, job} = Job.find(job.id)
      assert Job.passed?(job)
      assert job.agent_ip_address == "1.2.3.4"
      assert is_nil(job.agent_address_updated_at)
    end

    test "a finished callback that arrives after the update still finishes the job" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id))

      payload = Poison.encode!(%{"result" => "passed"})
      callback = Poison.encode!(%{"job_hash_id" => job.id, "payload" => payload})
      JobFinishedCallbackWorker.handle_message(callback)

      {:ok, job} = Job.find(job.id)
      assert Job.passed?(job)
      assert job.agent_ip_address == "10.0.0.7"
    end
  end
end
