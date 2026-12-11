defmodule Zebra.Workers.AgentUpdatedWorkerTest do
  use Zebra.DataCase

  alias InternalApi.Chmura.MQ.AgentUpdated.AgentUpdated
  alias Zebra.LegacyRepo, as: Repo
  alias Zebra.Models.Job
  alias Zebra.Workers.AgentUpdatedWorker, as: W
  alias Zebra.Workers.JobFinishedCallbackWorker

  @agent_id Ecto.UUID.generate()

  # The factory's started job runs on 1.2.3.4, ctrl port 443, ssh port 60000.
  @old {"1.2.3.4", 443, 60_000}

  @key "agent-events-test-key-0123456789abcdef"

  setup do
    Application.put_env(:zebra, :agent_events_signing_keys, @key)
    on_exit(fn -> Application.delete_env(:zebra, :agent_events_signing_keys) end)

    purge_dead_letters()
  end

  # The signed input documented on AgentUpdated, built independently of the
  # worker.
  defp hmac(message, key) do
    input =
      Enum.join(
        [
          "agent_updated",
          message.agent_id,
          message.job_id,
          message.ip_address,
          message.ctrl_port,
          message.ssh_port,
          (message.at && message.at.seconds) || 0,
          (message.at && message.at.nanos) || 0,
          message.agent_type
        ],
        "\n"
      )

    :crypto.mac(:hmac, :sha256, key, input)
  end

  defp with_dead_letter_queue(fun) do
    {:ok, conn} = AMQP.Connection.open(Application.get_env(:zebra, :amqp_url))
    {:ok, chan} = AMQP.Channel.open(conn)

    {:ok, _} =
      AMQP.Queue.declare(chan, W.dead_letter_queue(),
        durable: true,
        arguments: [{"x-message-ttl", :long, 604_800_000}]
      )

    try do
      fun.(chan)
    after
      AMQP.Connection.close(conn)
    end
  end

  defp purge_dead_letters do
    with_dead_letter_queue(fn chan -> AMQP.Queue.purge(chan, W.dead_letter_queue()) end)
  end

  defp dead_letters do
    Process.sleep(100)
    with_dead_letter_queue(fn chan -> AMQP.Queue.message_count(chan, W.dead_letter_queue()) end)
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
        key -> hmac(message, key)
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

    test "the signature matches the publisher's for the documented input" do
      # Same values, key and digest as the publisher's own test.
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

      assert Base.encode16(W.sign(message, "k"), case: :lower) ==
               "73d7be8da9c42364de0d47ffb6b10a066eab905a8fdd5558bc2d4b5ca2ae1bcd"
    end

    test "a message signed as documented is applied (cross-language vector)" do
      # Publishers check their signing against this vector.
      agent_id = "6f1c2a7e-3b4d-4e5f-8a9b-0c1d2e3f4a5b"
      job_id = "0b9a8c7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d"
      job = started_job(%{agent_id: agent_id})

      {1, _} =
        Repo.update_all(Ecto.Query.from(j in Job, where: j.id == ^job.id), set: [id: job_id])

      raw =
        AgentUpdated.new(
          agent_id: agent_id,
          job_id: job_id,
          ip_address: "203.0.113.5",
          ctrl_port: 8443,
          ssh_port: 22,
          at: timestamp(1_700_000_000, 5),
          agent_type: "e1-standard-2",
          signature:
            Base.decode16!("7b12d1b72d45b1eda634413720328c8fef66c6e67cab72f60cb397cf44fb71f8",
              case: :lower
            )
        )
        |> AgentUpdated.encode()

      assert :ok = W.handle_message(raw)

      assert address(job_id) == {"203.0.113.5", 8443, 22}
      assert dead_letters() == 0
    end

    test "an unsigned or wrongly signed message is dead-lettered" do
      job = started_job()

      assert :ok = W.handle_message(message(job.id, key: nil))
      assert :ok = W.handle_message(message(job.id, key: "another-key-that-is-long-enough-000"))
      assert :ok = W.handle_message(message(job.id, tamper: [signature: <<1, 2, 3>>]))

      assert address(job.id) == @old
      assert dead_letters() == 3
    end

    test "a message changed after signing is dead-lettered" do
      job = started_job()

      tampers = [
        [agent_id: Ecto.UUID.generate()],
        [ip_address: "198.51.100.9"],
        [ctrl_port: 9443],
        [ssh_port: 2223],
        [at: timestamp(1_700_000_001)],
        [agent_type: "e1-standard-4"]
      ]

      for tamper <- tampers do
        assert :ok = W.handle_message(message(job.id, tamper: tamper)), "for #{inspect(tamper)}"
        assert address(job.id) == @old, "for #{inspect(tamper)}"
      end

      assert dead_letters() == length(tampers)
    end

    test "a message signed with any of the configured keys is applied" do
      old_key = "previous-key-0123456789abcdef-01234"
      Application.put_env(:zebra, :agent_events_signing_keys, " #{old_key} , #{@key},")

      job = started_job()
      assert :ok = W.handle_message(message(job.id, key: old_key, at: timestamp(100)))
      assert address(job.id) == {"10.0.0.7", 8443, 2222}

      assert :ok = W.handle_message(message(job.id, ip: "10.0.0.8", at: timestamp(200)))
      assert address(job.id) == {"10.0.0.8", 8443, 2222}

      assert dead_letters() == 0
    end

    test "every message is dead-lettered while the keys are missing or too short" do
      job = started_job()

      for keys <- [nil, "", ",", "short-key"] do
        Application.put_env(:zebra, :agent_events_signing_keys, keys)

        assert :ok = W.handle_message(message(job.id))
        assert address(job.id) == @old
      end

      assert dead_letters() == 4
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

  describe ".check_signing_keys" do
    test "returns every configured key, trimmed, skipping empty entries" do
      Application.put_env(:zebra, :agent_events_signing_keys, " #{@key} ,, #{@key}-2 ,")

      assert W.check_signing_keys() == {:ok, [@key, "#{@key}-2"]}
    end

    test "fails without keys or with a key shorter than 32 bytes" do
      for keys <- [nil, "", " , ", "short", "#{@key},short", String.duplicate("k", 31)] do
        Application.put_env(:zebra, :agent_events_signing_keys, keys)

        assert {:error, _} = W.check_signing_keys(), "for #{inspect(keys)}"
      end

      Application.put_env(:zebra, :agent_events_signing_keys, String.duplicate("k", 32))
      assert {:ok, _} = W.check_signing_keys()
    end
  end

  describe "key list format shared with the publisher" do
    test "\" k1 , k2\\n,\" is the two keys, and either one verifies" do
      k1 = String.duplicate("1", 32)
      k2 = String.duplicate("2", 32)
      Application.put_env(:zebra, :agent_events_signing_keys, " #{k1} , #{k2}\n,")

      assert W.check_signing_keys() == {:ok, [k1, k2]}

      job = started_job()
      assert :ok = W.handle_message(message(job.id, key: k1, at: timestamp(100)))
      assert address(job.id) == {"10.0.0.7", 8443, 2222}

      assert :ok = W.handle_message(message(job.id, key: k2, ip: "10.0.0.8", at: timestamp(200)))
      assert address(job.id) == {"10.0.0.8", 8443, 2222}

      assert dead_letters() == 0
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
