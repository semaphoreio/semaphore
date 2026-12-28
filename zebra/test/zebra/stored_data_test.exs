defmodule Zebra.StoredDataTest do
  @moduledoc """
  The form of the data that outlives a release: job specs in the database, page tokens that
  clients hold, and messages that other services read from the queue.
  """
  use Zebra.DataCase

  alias Semaphore.Jobs.V1alpha.Job.Spec
  alias Support.Factories
  alias Zebra.Models.Job

  @full_spec %{
    "project_id" => "00000000-0000-4000-8000-0000000000aa",
    "agent" => %{
      "machine" => %{"type" => "e1-standard-2", "os_image" => "ubuntu2204"},
      "containers" => [
        %{
          "name" => "main",
          "image" => "ruby:3",
          "command" => "",
          "env_vars" => [%{"name" => "A", "value" => " b "}],
          "secrets" => [%{"name" => "docker"}]
        }
      ],
      "image_pull_secrets" => [%{"name" => "pull"}]
    },
    "secrets" => [%{"name" => "aws"}],
    "env_vars" => [%{"name" => "TEXT", "value" => "žluťoučký ☃\n\"quoted\""}],
    "files" => [%{"path" => "/a", "content" => "YQ=="}],
    "commands" => ["echo 1", ""],
    "epilogue_commands" => ["old"],
    "epilogue_always_commands" => ["always"],
    "epilogue_on_pass_commands" => ["pass"],
    "epilogue_on_fail_commands" => ["fail"]
  }

  @empty_spec %{
    "project_id" => "",
    "agent" => nil,
    "secrets" => [],
    "env_vars" => [],
    "files" => [],
    "commands" => [],
    "epilogue_commands" => [],
    "epilogue_always_commands" => [],
    "epilogue_on_pass_commands" => [],
    "epilogue_on_fail_commands" => []
  }

  describe "the spec of a job" do
    test "is stored with exactly these keys" do
      assert @full_spec |> Job.decode_spec() |> Job.encode_spec() == @full_spec
      assert Job.encode_spec(Spec.new()) == @empty_spec
    end

    test "is read as messages" do
      spec = Job.decode_spec(@full_spec)

      assert %Spec{agent: %Spec.Agent{machine: %Spec.Agent.Machine{type: "e1-standard-2"}}} = spec

      assert %Spec{env_vars: [%Spec.EnvVar{name: "TEXT"}], secrets: [%Spec.Secret{name: "aws"}]} =
               spec

      assert [%Spec.Agent.Container{env_vars: [%Spec.EnvVar{value: " b "}]}] =
               spec.agent.containers

      assert Spec.decode(Spec.encode(spec)) == spec
    end

    test "is read when keys are missing, unknown or empty" do
      stored = %{
        "commands" => nil,
        "agent" => %{"machine" => %{"type" => "x"}},
        "restricted_job" => true
      }

      spec = Job.decode_spec(stored)

      assert spec.commands == []
      assert spec.project_id == ""
      assert spec.agent.machine.type == "x"
      assert spec.agent.machine.os_image == ""
      assert spec.agent.containers == []
      assert Job.decode_spec(%{}).agent == nil
    end
  end

  describe "text in the database" do
    test "keeps its blanks" do
      assert {:ok, job} =
               Factories.Job.create(:pending, %{name: "  build  ", machine_os_image: " x "})

      assert {:ok, %{name: "  build  ", machine_os_image: " x "}} = Job.find(job.id)
    end

    test "that is blank isn't a name" do
      for name <- ["", "  ", "\n"] do
        assert {:error, changeset} = Factories.Job.create(:pending, %{name: name})
        assert %{name: ["can't be blank"]} = errors_on(changeset)
      end
    end
  end

  test "the page tokens of the lists" do
    times = for day <- 1..3, do: DateTime.new!(Date.new!(2026, 1, day), ~T[10:00:00])

    ids =
      for {time, number} <- Enum.with_index(times, 1) do
        id = "00000000-0000-4000-8000-00000000000#{number}"
        {:ok, job} = Factories.Job.create(:finished, %{created_at: time, finished_at: time})

        {1, _} =
          LegacyRepo.update_all(from(j in Job, where: j.id == ^job.id),
            set: [id: id, created_at: time, finished_at: time]
          )

        id
      end

    # Tokens for the second page that an earlier version gave out
    tokens = %{
      BY_FINISH_TIME_ASC:
        "g3QAAAACZAALZmluaXNoZWRfYXR0AAAADWQACl9fc3RydWN0X19kAA9FbGl4aXIuRGF0ZVRpbWVkAAhjYWxlbmRh" <>
          "cmQAE0VsaXhpci5DYWxlbmRhci5JU09kAANkYXlhAWQABGhvdXJhCmQAC21pY3Jvc2Vjb25kaAJhAGEAZAAGbWlu" <>
          "dXRlYQBkAAVtb250aGEBZAAGc2Vjb25kYQBkAApzdGRfb2Zmc2V0YQBkAAl0aW1lX3pvbmVtAAAAB0V0Yy9VVENk" <>
          "AAp1dGNfb2Zmc2V0YQBkAAR5ZWFyYgAAB-pkAAl6b25lX2FiYnJtAAAAA1VUQ2QAAmlkbQAAACQwMDAwMDAwMC0w" <>
          "MDAwLTQwMDAtODAwMC0wMDAwMDAwMDAwMDE=",
      BY_CREATION_TIME_DESC:
        "g3QAAAACZAAKY3JlYXRlZF9hdHQAAAANZAAKX19zdHJ1Y3RfX2QAD0VsaXhpci5EYXRlVGltZWQACGNhbGVuZGFy" <>
          "ZAATRWxpeGlyLkNhbGVuZGFyLklTT2QAA2RheWEDZAAEaG91cmEKZAALbWljcm9zZWNvbmRoAmEAYQBkAAZtaW51" <>
          "dGVhAGQABW1vbnRoYQFkAAZzZWNvbmRhAGQACnN0ZF9vZmZzZXRhAGQACXRpbWVfem9uZW0AAAAHRXRjL1VUQ2QA" <>
          "CnV0Y19vZmZzZXRhAGQABHllYXJiAAAH6mQACXpvbmVfYWJicm0AAAADVVRDZAACaWRtAAAAJDAwMDAwMDAwLTAw" <>
          "MDAtNDAwMC04MDAwLTAwMDAwMDAwMDAwMw=="
    }

    for {order, ids} <- [BY_FINISH_TIME_ASC: ids, BY_CREATION_TIME_DESC: Enum.reverse(ids)] do
      [first, second, third] = ids
      assert {[^first], token} = page(order, "")
      assert {[^second], _token} = page(order, token)
      assert {[^second], token} = page(order, tokens[order])
      assert {[^third], ""} = page(order, token)
    end
  end

  test "the messages about a finished job" do
    alias InternalApi.ServerFarm.MQ.JobStateExchange.JobFinished

    {:ok, connection} = AMQP.Connection.open(Application.fetch_env!(:zebra, :amqp_url))
    {:ok, channel} = AMQP.Channel.open(connection)
    :ok = AMQP.Exchange.declare(channel, "server_farm.job_state_exchange", :direct, durable: true)
    {:ok, %{queue: queue}} = AMQP.Queue.declare(channel, "", exclusive: true)

    :ok =
      AMQP.Queue.bind(channel, queue, "server_farm.job_state_exchange",
        routing_key: "job_finished"
      )

    {:ok, job} = Factories.Job.create(:finished, %{finished_at: ~U[2026-01-02 03:04:05Z]})
    :ok = Job.publish_event(job, "job_finished", ~U[2026-01-02 03:04:05Z])

    {message, %{persistent: true}} = wait_for_message(channel, queue)
    assert message == <<10, 36, job.id::binary, 18, 6, 8, 165, 235, 220, 202, 6>>
    assert %{self_hosted: false} = JobFinished.decode(message)

    AMQP.Connection.close(connection)
  end

  defp wait_for_message(channel, queue) do
    case AMQP.Basic.get(channel, queue, no_ack: true) do
      {:ok, message, properties} ->
        {message, properties}

      {:empty, _} ->
        Process.sleep(20)
        wait_for_message(channel, queue)
    end
  end

  defp page(order, token) do
    query = %{
      org_id: Factories.Job.org_id(),
      job_states: ["finished"],
      finished_at_gte: ~U[2020-01-01 00:00:00Z],
      created_at_gte: nil,
      created_at_lte: nil,
      ppl_ids: [],
      only_debug_jobs: false,
      machine_types: []
    }

    pagination = %{order: order, page_size: 1, page_token: token}
    {:ok, jobs, token} = Zebra.Apis.InternalJobApi.Lister.list_jobs(query, pagination)
    {Enum.map(jobs, & &1.id), token}
  end
end
