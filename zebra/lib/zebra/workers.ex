defmodule Zebra.Workers do
  require Logger

  @all [
    %{name: Zebra.Workers.JobDeletionPolicyMarker, flag: "START_JOB_DELETION_POLICY_MARKER"},
    %{name: Zebra.Workers.JobDeletionPolicyWorker, flag: "START_JOB_DELETION_POLICY_WORKER"},
    %{name: Zebra.Workers.JobStartedCallbackWorker, flag: "START_JOB_STARTED_CALLBACK_WORKER"},
    %{name: Zebra.Workers.JobFinishedCallbackWorker, flag: "START_JOB_FINISHED_CALLBACK_WORKER"},
    %{name: Zebra.Workers.JobTeardownCallbackWorker, flag: "START_JOB_TEARDOWN_CALLBACK_WORKER"},
    %{name: Zebra.Workers.TaskFinisher, flag: "START_TASK_FINISHER_WORKER"},
    %{name: Zebra.Workers.TaskFailFast, flag: "START_TASK_FAIL_FAST_WORKER"},
    %{name: Zebra.Workers.Dispatcher, flag: "START_DISPATCHER_WORKER"},
    %{name: Zebra.Workers.JobRequestFactory, flag: "START_JOB_REQUEST_FACTORY"},
    %{name: Zebra.Workers.Scheduler, flag: "START_SCHEDULER_WORKER"},
    %{name: Zebra.Workers.JobStopper, flag: "START_JOB_STOPPER"},
    %{name: Zebra.Workers.JobTerminator, flag: "START_JOB_TERMINATOR"},
    %{name: Zebra.Workers.WaitingJobTerminator, flag: "START_WAITING_JOB_TERMINATOR"},
    %{name: Zebra.UsagePublisher, flag: "START_USAGE_PUBLISHER"},
    %{name: Zebra.QuantumScheduler, flag: "START_MONITOR"}
  ]

  def active do
    @all
    |> Enum.filter(fn s -> System.get_env(s.flag) == "true" end)
    |> Enum.concat(agent_lost_worker())
    |> Enum.concat(agent_updated_worker())
    |> Enum.concat([
      # Cache invalidator should always be started,
      %{name: Zebra.FeatureProviderInvalidatorWorker}
    ])
    |> Enum.map(fn %{name: name} -> name end)
  end

  # Lost agents and agent address changes are reported only by the secondary
  # agent provider. Unless START_AGENT_LOST_WORKER or START_AGENT_UPDATED_WORKER
  # says otherwise, each worker runs next to the teardown callback worker
  # whenever that provider is configured.
  def agent_lost_worker,
    do: hosted_agent_event_worker(Zebra.Workers.AgentLostWorker, "START_AGENT_LOST_WORKER")

  # The worker only accepts signed messages. Without valid keys it is left out
  # and everything else keeps running; boot/0 reports that once.
  def agent_updated_worker do
    if agent_updated_worker_disabled_reason(), do: [], else: requested_agent_updated_worker()
  end

  defp requested_agent_updated_worker,
    do: hosted_agent_event_worker(Zebra.Workers.AgentUpdatedWorker, "START_AGENT_UPDATED_WORKER")

  defp agent_updated_worker_disabled_reason do
    with [_] <- requested_agent_updated_worker(),
         {:error, reason} <- Zebra.Workers.AgentUpdatedWorker.check_signing_keys() do
      reason
    else
      _ -> nil
    end
  end

  @doc """
  The workers to start, decided once at startup. A worker that was asked for
  but can not run is reported here, once, instead of on every active/0 call
  (the health check calls it on every probe).
  """
  def boot do
    reason = agent_updated_worker_disabled_reason()

    if reason do
      Logger.error("Not starting the agent updated worker: #{reason}")
      Zebra.Workers.AgentUpdatedWorker.declare_queue()
    end

    Watchman.submit("agent_updated.worker.disabled", if(reason, do: 1, else: 0), :gauge)

    active()
  end

  defp hosted_agent_event_worker(name, flag) do
    start? =
      case System.get_env(flag) do
        "true" ->
          true

        "false" ->
          false

        _ ->
          System.get_env("START_JOB_TEARDOWN_CALLBACK_WORKER") == "true" and
            Zebra.Workers.Agent.HostedAgent.secondary_endpoint_configured?()
      end

    if start?, do: [%{name: name}], else: []
  end
end
