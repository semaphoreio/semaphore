defmodule Zebra.Workers.JobFinishedCallbackWorker do
  use Tackle.Consumer,
    url: Application.get_env(:zebra, :amqp_url),
    exchange: "job_callbacks",
    routing_key: "finished",
    service: "zebra.callbacks",
    retry_limit: 3000,
    retry_delay: 10,
    # Not a literal: the check of it in the library would have a branch that nothing reaches
    dead_letter_queue: Application.get_env(:zebra, :dead_letter_queue, true)

  alias Zebra.Models.Job

  def handle_message(raw_message) do
    Watchman.benchmark("finished_callback.process.duration", fn ->
      message = Poison.decode!(raw_message)
      job_id = message["job_hash_id"]
      result = extract_result(message)

      Zebra.LegacyRepo.transaction(fn ->
        log(job_id, "Looking up job.")

        case Job.find(job_id) do
          {:ok, job} ->
            log(job_id, "Job found.")
            finish(job, result)

          {:error, :not_found} ->
            log(job_id, "Job not found, dropping callback.")
        end
      end)

      :ok
    end)
  end

  defp finish(job, result) do
    job_id = job.id
    log(job_id, "Transitioning from #{job.aasm_state} -> finished with '#{result}' result.")

    if Job.finished?(job) do
      log(job_id, "Job already finished")
    else
      case Job.finish(job, result) do
        {:ok, _} ->
          log(job_id, "Job finished")

        {:error, reason} ->
          log(job_id, "Job could not be finished: #{inspect(reason)}, dropping callback.")
      end
    end
  end

  def extract_result(message) do
    result = Poison.decode!(message["payload"])["result"]

    # handle broken payloads
    if result == nil do
      "failed"
    else
      result
    end
  end

  def log(job_id, message) do
    Logger.info("[JOB FINISHED CALLBACK_WORKER][job_id: #{job_id}] #{message}")
  end
end
