defmodule Zebra.Workers.AgentUpdatedWorker do
  @moduledoc """
  Records the new address of a hosted agent whose address changed while its
  job runs.

  The secondary agent provider publishes AgentUpdated when the network address
  of an occupied agent changes. Everything that talks to the agent of a running
  job (log fetch through Describe, job stop, SSH debug) reads the address from
  the job, so the job's agent ip address, ctrl port and ssh port are replaced.
  The job's state is never changed.

  Delivery is at least once and not ordered. The job keeps the time the
  provider observed its address, and only a strictly newer address replaces
  it. A message for an agent no job holds, or for a job that is finished,
  unknown, not served by the secondary provider, or that runs on a different
  agent is dropped, and so is a message that does not carry a usable address.

  The dispatcher holds the job's row lock from occupy until it records the
  agent, so a message for a job without a recorded agent is about an occupy
  that did not go through. It is dropped as well.
  """

  use Tackle.Consumer,
    url: Application.get_env(:zebra, :amqp_url),
    exchange: "hosted_agent_events",
    routing_key: "agent_updated",
    service: "zebra.hosted_agent_events",
    retry_limit: 30,
    retry_delay: 10

  require Logger
  alias InternalApi.Chmura.MQ.AgentUpdated.AgentUpdated
  alias Zebra.LegacyRepo, as: Repo
  alias Zebra.Models.Job
  alias Zebra.Workers.Agent.HostedAgent

  def handle_message(raw_message) do
    Watchman.benchmark("agent_updated.process.duration", fn ->
      outcome =
        case decode(raw_message) do
          {:ok, message} ->
            log(message.job_id, "Agent '#{message.agent_id}' moved to #{address(message)}")
            {:ok, outcome} = Repo.transaction(fn -> process(message) end)
            outcome

          {:error, :idle} ->
            :idle

          {:error, outcome} when outcome in [:no_key, :unsigned, :bad_signature] ->
            Logger.error("[AGENT UPDATED WORKER] Dead-lettering message: #{outcome}")
            :ok = dead_letter(raw_message)
            outcome

          {:error, reason} ->
            Logger.warning("[AGENT UPDATED WORKER] Dropping malformed message: #{reason}")
            :malformed
        end

      Watchman.increment({"agent_updated.processed", [Atom.to_string(outcome)]})

      :ok
    end)
  end

  defp process(message) do
    case Job.find_for_update(message.job_id) do
      {:ok, job} ->
        update(job, message)

      {:error, :not_found} ->
        log(message.job_id, "Job not found, dropping message.")
        :not_found
    end
  end

  defp update(job, message) do
    cond do
      Job.finished?(job) ->
        log(job.id, "Job already finished.")
        :already_finished

      not Job.hosted?(job.machine_type) ->
        log(job.id, "Job is not on a hosted agent, ignoring.")
        :ignored

      job.agent_id in [nil, ""] ->
        log(job.id, "Job has no agent recorded, ignoring.")
        :ignored

      job.agent_id != message.agent_id ->
        log(job.id, "Job runs on agent '#{job.agent_id}', not '#{message.agent_id}', ignoring.")
        :ignored

      job.agent_provider != HostedAgent.secondary_provider() ->
        log(job.id, "Job's agent is not from the secondary provider, ignoring.")
        :ignored

      not newer?(message.at, job.agent_address_updated_at) ->
        log(job.id, "Address observed at #{message.at} is not newer, ignoring.")
        :stale

      true ->
        save(job, message)
    end
  end

  defp newer?(_at, nil), do: true
  defp newer?(at, updated_at), do: DateTime.compare(at, updated_at) == :gt

  defp save(job, message) do
    params = %{
      agent_ip_address: message.ip_address,
      agent_ctrl_port: message.ctrl_port,
      port: message.ssh_port,
      agent_address_updated_at: message.at
    }

    case Job.update(job, params) do
      {:ok, _} ->
        log(job.id, "Agent address is now #{address(message)}")
        :updated

      {:error, e} ->
        raise "could not update the agent address of job #{job.id}: #{inspect(e)}"
    end
  end

  # Returns the message with `at` as a DateTime, or why it can not be used.
  defp decode(raw_message) do
    with {:ok, message} <- decode_payload(raw_message),
         :ok <- verify(message),
         :ok <- held(message.job_id),
         {:ok, _} <- Ecto.UUID.cast(message.agent_id) |> or_error("invalid agent id"),
         :ok <- single_line(message.agent_type, "invalid agent type"),
         {:ok, _} <- Ecto.UUID.cast(message.job_id) |> or_error("invalid job id"),
         :ok <- ip_address(message.ip_address),
         :ok <- port(message.ctrl_port, "ctrl port"),
         :ok <- port(message.ssh_port, "ssh port"),
         {:ok, at} <- timestamp(message.at) do
      {:ok, %{message | at: at}}
    end
  end

  # The protobuf decoder raises different errors on a broken payload.
  defp decode_payload(raw_message) do
    {:ok, AgentUpdated.decode(raw_message)}
  rescue
    _ -> {:error, "undecodable payload"}
  end

  @min_key_bytes 32

  @doc """
  Checks the keys AgentUpdated messages may be signed with, from the comma
  separated AGENT_EVENTS_SIGNING_KEYS (entries trimmed, empty ones skipped).
  More than one key lets the provider rotate its key without dropping
  messages. Every key must be at least #{@min_key_bytes} bytes.
  """
  def check_signing_keys do
    keys = signing_keys()

    cond do
      keys == [] ->
        {:error, "AGENT_EVENTS_SIGNING_KEYS is empty"}

      Enum.any?(keys, &(byte_size(&1) < @min_key_bytes)) ->
        {:error,
         "every key in AGENT_EVENTS_SIGNING_KEYS must be at least #{@min_key_bytes} bytes"}

      true ->
        {:ok, keys}
    end
  end

  defp signing_keys do
    (Application.get_env(:zebra, :agent_events_signing_keys) || "")
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  # The provider signs every message with a key both sides share, so that
  # nothing else that can publish to the exchange can point a job at another
  # address. See the signature field of AgentUpdated for the signed input.
  defp verify(message) do
    case check_signing_keys() do
      {:ok, keys} -> verify(message, keys)
      {:error, _} -> {:error, :no_key}
    end
  end

  defp verify(message, keys) do
    cond do
      message.signature in [nil, ""] ->
        {:error, :unsigned}

      Enum.any?(keys, &Plug.Crypto.secure_compare(sign(message, &1), message.signature)) ->
        :ok

      true ->
        {:error, :bad_signature}
    end
  end

  @doc false
  def sign(message, key) do
    at = message.at || %Google.Protobuf.Timestamp{seconds: 0, nanos: 0}

    input =
      Enum.join(
        [
          "agent_updated",
          message.agent_id,
          message.job_id,
          message.ip_address,
          message.ctrl_port,
          message.ssh_port,
          at.seconds,
          at.nanos,
          message.agent_type
        ],
        "\n"
      )

    :crypto.mac(:hmac, :sha256, key, input)
  end

  @doc """
  The queue that unsigned or wrongly signed messages are moved to, untouched,
  for inspection. They are never retried: no retry makes them valid.
  """
  def dead_letter_queue, do: "#{queue()}.dead"

  @doc false
  def queue, do: "zebra.hosted_agent_events.agent_updated"

  # Waits for the broker to confirm the copy before the original is acked.
  # Without a confirm this raises, and the original is retried.
  defp dead_letter(raw_message) do
    with_channel(fn channel ->
      :ok = AMQP.Confirm.select(channel)
      :ok = AMQP.Basic.publish(channel, "", dead_letter_queue(), raw_message, persistent: true)
      true = AMQP.Confirm.wait_for_confirms(channel, 5_000)
      :ok
    end)
  end

  @doc """
  Declares and binds the worker's queue as the consumer would, for when the
  worker does not start: updates then wait in the queue instead of being
  lost, and are processed once the worker runs. The queue's arguments must
  stay the consumer's (none), or the consumer could not declare it later;
  limits on it come from a broker policy. Never raises: a broker that can not
  be reached here does not stop zebra.
  """
  def declare_queue do
    with_channel(fn channel ->
      exchange = queue()
      :ok = AMQP.Exchange.direct(channel, exchange, durable: true)
      :ok = AMQP.Exchange.direct(channel, "hosted_agent_events", durable: true)

      :ok =
        AMQP.Exchange.bind(channel, exchange, "hosted_agent_events", routing_key: "agent_updated")

      {:ok, _} = AMQP.Queue.declare(channel, queue(), durable: true)
      :ok = AMQP.Queue.bind(channel, queue(), exchange, routing_key: "agent_updated")
      :ok
    end)
  rescue
    e ->
      Logger.error("[AGENT UPDATED WORKER] Could not declare its queue: #{Exception.message(e)}")
      :error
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

  # An agent that no job holds has nothing to update here.
  defp held(""), do: {:error, :idle}
  defp held(_job_id), do: :ok

  defp or_error(:error, reason), do: {:error, reason}
  defp or_error(ok, _reason), do: ok

  # A newline would make the signed input ambiguous.
  defp single_line(value, reason) do
    if is_binary(value) and not String.contains?(value, "\n"),
      do: :ok,
      else: {:error, reason}
  end

  defp ip_address(value) when is_binary(value) and value != "" do
    case :inet.parse_strict_address(String.to_charlist(value)) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, "invalid ip address"}
    end
  end

  defp ip_address(_), do: {:error, "missing ip address"}

  defp port(value, _name) when is_integer(value) and value > 0 and value < 65_536, do: :ok
  defp port(_value, name), do: {:error, "invalid #{name}"}

  defp timestamp(%Google.Protobuf.Timestamp{seconds: seconds, nanos: nanos})
       when is_integer(seconds) and seconds > 0 do
    case DateTime.from_unix(seconds * 1_000_000 + div(nanos || 0, 1_000), :microsecond) do
      {:ok, at} -> {:ok, at}
      {:error, _} -> {:error, "invalid timestamp"}
    end
  end

  defp timestamp(_), do: {:error, "missing timestamp"}

  defp address(message) do
    "#{message.ip_address} (ctrl port #{message.ctrl_port}, ssh port #{message.ssh_port})"
  end

  defp log(job_id, message) do
    Logger.info("[AGENT UPDATED WORKER][job_id: #{job_id}] #{message}")
  end
end
