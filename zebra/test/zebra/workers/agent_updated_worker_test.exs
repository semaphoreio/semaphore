defmodule Zebra.Workers.AgentUpdatedWorkerTest do
  use Zebra.DataCase

  alias InternalApi.Chmura.MQ.AgentUpdated.AgentUpdated
  alias Zebra.Models.Job
  alias Zebra.Workers.AgentUpdatedWorker, as: W
  alias Zebra.Workers.JobFinishedCallbackWorker

  @agent_id Ecto.UUID.generate()

  # The factory's started job runs on 1.2.3.4, ctrl port 443, ssh port 60000.
  @old {"1.2.3.4", 443, 60_000}

  @key "test-signing-key"

  setup do
    Application.put_env(:zebra, :agent_events_signing_key, @key)
    on_exit(fn -> Application.delete_env(:zebra, :agent_events_signing_key) end)
  end

  # Signed with @key unless :key says otherwise; :key nil leaves it unsigned.
  # :tamper changes fields after signing.
  defp message(job_id, opts \\ []) do
    message =
      AgentUpdated.new(
        agent_id: Keyword.get(opts, :agent_id, @agent_id),
        job_id: job_id,
        ip_address: Keyword.get(opts, :ip, "10.0.0.7"),
        ctrl_port: Keyword.get(opts, :ctrl_port, 8443),
        ssh_port: Keyword.get(opts, :ssh_port, 2222),
        at: Keyword.get(opts, :at, timestamp(1_700_000_000)),
        agent_type: Keyword.get(opts, :agent_type, "e1-standard-2")
      )

    signature =
      case Keyword.get(opts, :key, @key) do
        nil -> ""
        key -> W.sign(message, key)
      end

    %{message | signature: signature}
    |> Map.merge(Map.new(Keyword.get(opts, :tamper, [])))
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
            [agent_id: "not-a-uuid"],
            [agent_type: "e1-standard-2\nx"],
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

    test "the signature covers the documented input" do
      message =
        AgentUpdated.new(
          agent_id: "a1",
          job_id: "j1",
          ip_address: "203.0.113.5",
          ctrl_port: 8443,
          ssh_port: 22,
          at: timestamp(1_700_000_000, 5),
          agent_type: "e1-standard-2"
        )

      input = "agent_updated\na1\nj1\n203.0.113.5\n8443\n22\n1700000000\n5\ne1-standard-2"
      assert W.sign(message, "k") == :crypto.mac(:hmac, :sha256, "k", input)
    end

    test "an unsigned or wrongly signed message is dropped" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, key: nil))
      assert :ok = W.handle_message(message(job.id, key: "another-key"))
      assert :ok = W.handle_message(message(job.id, tamper: [signature: <<1, 2, 3>>]))

      assert address(job.id) == @old
    end

    test "a message changed after signing is dropped" do
      job = started_job()

      for tamper <- [
            [ip_address: "198.51.100.9"],
            [ctrl_port: 9443],
            [ssh_port: 2223],
            [at: timestamp(1_700_000_001)],
            [agent_type: "e1-standard-4"]
          ] do
        assert :ok = W.handle_message(message(job.id, tamper: tamper)), "for #{inspect(tamper)}"
        assert address(job.id) == @old, "for #{inspect(tamper)}"
      end
    end

    test "every message is dropped while no signing key is configured" do
      job = started_job()

      for key <- [nil, ""] do
        Application.put_env(:zebra, :agent_events_signing_key, key)

        assert :ok = W.handle_message(message(job.id))
        assert address(job.id) == @old
      end
    end

    test "a signed message with a public address is applied" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, ip: "203.0.113.5"))

      assert address(job.id) == {"203.0.113.5", 8443, 2222}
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
