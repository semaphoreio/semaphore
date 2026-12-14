defmodule Zebra.Workers.Test do
  use ExUnit.Case, async: false

  test "no environment variables set => only default workers start" do
    assert Zebra.Workers.active() == [
             Zebra.FeatureProviderInvalidatorWorker
           ]
  end

  describe "with environment variables set" do
    setup do
      System.put_env("START_JOB_STOPPER", "true")
      System.put_env("START_TASK_FAIL_FAST_WORKER", "true")
      System.put_env("START_TASK_FINISHER_WORKER", "true")
      System.put_env("START_JOB_DELETION_POLICY_MARKER", "true")
      System.put_env("START_JOB_DELETION_POLICY_WORKER", "true")

      on_exit(fn ->
        System.put_env("START_JOB_STOPPER", "false")
        System.put_env("START_TASK_FAIL_FAST_WORKER", "false")
        System.put_env("START_TASK_FINISHER_WORKER", "false")
        System.put_env("START_JOB_DELETION_POLICY_MARKER", "false")
        System.put_env("START_JOB_DELETION_POLICY_WORKER", "false")
      end)
    end

    test "active workers are returned" do
      assert Zebra.Workers.active() == [
               Zebra.Workers.JobDeletionPolicyMarker,
               Zebra.Workers.JobDeletionPolicyWorker,
               Zebra.Workers.TaskFinisher,
               Zebra.Workers.TaskFailFast,
               Zebra.Workers.JobStopper,
               Zebra.FeatureProviderInvalidatorWorker
             ]
    end
  end

  describe "agent lost worker" do
    setup do
      Application.put_env(:zebra, :agent_events_signing_keys, String.duplicate("k", 32))

      on_exit(fn ->
        Application.delete_env(:zebra, :agent_events_signing_keys)
        System.delete_env("START_AGENT_LOST_WORKER")
        System.delete_env("START_JOB_TEARDOWN_CALLBACK_WORKER")
        Application.delete_env(:zebra, :chmura_secondary_endpoint)
      end)
    end

    test "starts next to the teardown callback worker when the secondary provider is configured" do
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")
      Application.put_env(:zebra, :chmura_secondary_endpoint, "localhost:50051")

      assert Zebra.Workers.AgentLostWorker in Zebra.Workers.active()
      assert Zebra.Workers.JobTeardownCallbackWorker in Zebra.Workers.active()
    end

    test "does not start without a secondary provider" do
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")

      refute Zebra.Workers.AgentLostWorker in Zebra.Workers.active()

      Application.put_env(:zebra, :chmura_secondary_endpoint, "")

      refute Zebra.Workers.AgentLostWorker in Zebra.Workers.active()
    end

    test "does not start where the teardown callback worker does not run" do
      Application.put_env(:zebra, :chmura_secondary_endpoint, "localhost:50051")

      refute Zebra.Workers.AgentLostWorker in Zebra.Workers.active()
    end

    test "START_AGENT_LOST_WORKER overrides the default" do
      System.put_env("START_AGENT_LOST_WORKER", "true")

      assert Zebra.Workers.AgentLostWorker in Zebra.Workers.active()

      System.put_env("START_AGENT_LOST_WORKER", "false")
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")
      Application.put_env(:zebra, :chmura_secondary_endpoint, "localhost:50051")

      refute Zebra.Workers.AgentLostWorker in Zebra.Workers.active()
    end
  end

  describe "agent updated worker" do
    setup do
      Application.put_env(:zebra, :agent_events_signing_keys, String.duplicate("k", 32))

      on_exit(fn ->
        Application.delete_env(:zebra, :agent_events_signing_keys)
        System.delete_env("START_AGENT_UPDATED_WORKER")
        System.delete_env("START_AGENT_LOST_WORKER")
        System.delete_env("START_JOB_TEARDOWN_CALLBACK_WORKER")
        Application.delete_env(:zebra, :chmura_secondary_endpoint)
      end)
    end

    test "starts next to the teardown callback worker when the secondary provider is configured" do
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")
      Application.put_env(:zebra, :chmura_secondary_endpoint, "localhost:50051")

      assert Zebra.Workers.AgentUpdatedWorker in Zebra.Workers.active()
    end

    test "does not start without a secondary provider or the teardown callback worker" do
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")

      refute Zebra.Workers.AgentUpdatedWorker in Zebra.Workers.active()

      System.delete_env("START_JOB_TEARDOWN_CALLBACK_WORKER")
      Application.put_env(:zebra, :chmura_secondary_endpoint, "localhost:50051")

      refute Zebra.Workers.AgentUpdatedWorker in Zebra.Workers.active()
    end

    test "START_AGENT_UPDATED_WORKER overrides the default, independently of the lost worker" do
      System.put_env("START_AGENT_UPDATED_WORKER", "true")

      assert Zebra.Workers.AgentUpdatedWorker in Zebra.Workers.active()
      refute Zebra.Workers.AgentLostWorker in Zebra.Workers.active()

      System.put_env("START_AGENT_UPDATED_WORKER", "false")
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")
      Application.put_env(:zebra, :chmura_secondary_endpoint, "localhost:50051")

      refute Zebra.Workers.AgentUpdatedWorker in Zebra.Workers.active()
      assert Zebra.Workers.AgentLostWorker in Zebra.Workers.active()
    end

    test "is left out without valid signing keys, while every other worker starts" do
      System.put_env("START_AGENT_UPDATED_WORKER", "true")
      System.put_env("START_AGENT_LOST_WORKER", "true")

      for keys <- [nil, "", " , ", "short", "#{String.duplicate("k", 32)},short"] do
        Application.put_env(:zebra, :agent_events_signing_keys, keys)

        active = Zebra.Workers.active()

        refute Zebra.Workers.AgentUpdatedWorker in active
        assert Zebra.Workers.AgentLostWorker in active
        assert Zebra.FeatureProviderInvalidatorWorker in active
      end
    end

    test "boot reports a missing key once and keeps its queue, active/0 stays silent" do
      System.put_env("START_AGENT_UPDATED_WORKER", "true")
      Application.put_env(:zebra, :agent_events_signing_keys, "short")
      delete_agent_updated_queue()
      on_exit(&delete_agent_updated_queue/0)

      log = ExUnit.CaptureLog.capture_log(fn -> send(self(), {:booted, Zebra.Workers.boot()}) end)
      assert_received {:booted, booted}

      assert log =~ "Not starting the agent updated worker"
      refute Zebra.Workers.AgentUpdatedWorker in booted

      log = ExUnit.CaptureLog.capture_log(fn -> Zebra.Workers.active() end)
      refute log =~ "Not starting the agent updated worker"

      # An update published while the worker is off waits in its queue.
      with_channel(fn channel ->
        :ok = AMQP.Basic.publish(channel, "hosted_agent_events", "agent_updated", "update")
        Process.sleep(200)
        assert {:ok, 1} = message_count(channel)
      end)
    end

    test "boot reports nothing and leaves the queue to the worker when it starts" do
      System.put_env("START_AGENT_UPDATED_WORKER", "true")
      delete_agent_updated_queue()

      log = ExUnit.CaptureLog.capture_log(fn -> send(self(), {:booted, Zebra.Workers.boot()}) end)
      assert_received {:booted, booted}

      refute log =~ "Not starting the agent updated worker"
      assert Zebra.Workers.AgentUpdatedWorker in booted
      with_channel(fn channel -> assert {:error, :not_found} = message_count(channel) end)
    end

    test "does not need signing keys where it does not start" do
      Application.delete_env(:zebra, :agent_events_signing_keys)

      refute Zebra.Workers.AgentUpdatedWorker in Zebra.Workers.active()

      System.put_env("START_AGENT_UPDATED_WORKER", "false")
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")
      Application.put_env(:zebra, :chmura_secondary_endpoint, "localhost:50051")

      refute Zebra.Workers.AgentUpdatedWorker in Zebra.Workers.active()
    end
  end

  defp with_channel(fun) do
    {:ok, connection} = AMQP.Connection.open(Application.get_env(:zebra, :amqp_url))

    try do
      {:ok, channel} = AMQP.Channel.open(connection)
      fun.(channel)
    after
      AMQP.Connection.close(connection)
    end
  end

  # A passive declare closes the channel when the queue is missing.
  defp message_count(channel) do
    case AMQP.Queue.declare(channel, Zebra.Workers.AgentUpdatedWorker.queue(), passive: true) do
      {:ok, %{message_count: count}} -> {:ok, count}
      _ -> {:error, :not_found}
    end
  catch
    :exit, _ -> {:error, :not_found}
  end

  defp delete_agent_updated_queue do
    with_channel(fn channel ->
      AMQP.Queue.delete(channel, Zebra.Workers.AgentUpdatedWorker.queue())
    end)
  end
end
