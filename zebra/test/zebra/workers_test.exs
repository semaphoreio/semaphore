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
      System.put_env("START_FINISHED_JOB_CLEANER", "true")
      System.put_env("START_FINISHED_JOB_REQUEST_TRIMMER", "true")

      on_exit(fn ->
        System.put_env("START_JOB_STOPPER", "false")
        System.put_env("START_TASK_FAIL_FAST_WORKER", "false")
        System.put_env("START_TASK_FINISHER_WORKER", "false")
        System.put_env("START_JOB_DELETION_POLICY_MARKER", "false")
        System.put_env("START_JOB_DELETION_POLICY_WORKER", "false")
        System.put_env("START_FINISHED_JOB_CLEANER", "false")
        System.put_env("START_FINISHED_JOB_REQUEST_TRIMMER", "false")
      end)
    end

    test "active workers are returned" do
      assert Zebra.Workers.active() == [
               Zebra.Workers.JobDeletionPolicyMarker,
               Zebra.Workers.JobDeletionPolicyWorker,
               Zebra.Workers.FinishedJobCleaner,
               Zebra.Workers.FinishedJobRequestTrimmer,
               Zebra.Workers.TaskFinisher,
               Zebra.Workers.TaskFailFast,
               Zebra.Workers.JobStopper,
               Zebra.FeatureProviderInvalidatorWorker
             ]
    end
  end

  describe "agent lost worker" do
    setup do
      on_exit(fn ->
        System.delete_env("START_JOB_TEARDOWN_CALLBACK_WORKER")
        System.delete_env("START_AGENT_LOST_WORKER")
      end)
    end

    test "starts next to the teardown callback worker" do
      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")

      assert Zebra.Workers.active() == [
               Zebra.Workers.JobTeardownCallbackWorker,
               Zebra.Workers.AgentLostWorker,
               Zebra.FeatureProviderInvalidatorWorker
             ]
    end

    test "does not start where the teardown callback worker does not run" do
      for value <- ["false", ""] do
        System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", value)

        refute Zebra.Workers.AgentLostWorker in Zebra.Workers.active()
      end
    end

    test "START_AGENT_LOST_WORKER overrides the default" do
      System.put_env("START_AGENT_LOST_WORKER", "true")
      assert Zebra.Workers.AgentLostWorker in Zebra.Workers.active()

      System.put_env("START_JOB_TEARDOWN_CALLBACK_WORKER", "true")
      System.put_env("START_AGENT_LOST_WORKER", "false")
      refute Zebra.Workers.AgentLostWorker in Zebra.Workers.active()
    end
  end
end
