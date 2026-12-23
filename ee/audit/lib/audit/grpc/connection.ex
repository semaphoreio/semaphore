defmodule Audit.Grpc.Connection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  The call runs in a process of its own. The adapter links the processes of the connection
  and of the answer to the one that calls, and changes how that one handles exits. This must
  not happen to the consumer and the scheduler.
  """

  alias GRPC.Client.Adapters.Mint

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 500

  def with_channel(endpoint, callback) do
    caller = self()

    {pid, monitor} =
      spawn_monitor(fn ->
        send(caller, {self(), run(endpoint, callback)})
        # Also ends the processes that are linked to this one
        exit(:shutdown)
      end)

    receive do
      {^pid, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, :process, ^pid, reason} ->
        {:error, "Error when opening connection: #{inspect(reason)}"}
    end
  end

  defp run(endpoint, callback) do
    with {:ok, channel} <- connect(new_channel(endpoint), now() + @connect_timeout) do
      try do
        callback.(channel)
      catch
        # The adapter exits when the connection ended before the call.
        :exit, _reason ->
          {:error, GRPC.RPCError.exception(:unavailable, "the connection is closed")}
      after
        Mint.disconnect(channel)
      end
    end
  end

  defp new_channel(endpoint) do
    [host, port] = String.split(endpoint, ":")

    %GRPC.Channel{adapter: Mint, scheme: "http", host: host, port: String.to_integer(port)}
  end

  # The adapter itself must not retry: it would also replace a connection that was dropped,
  # and the call that was sent in between would wait for its whole timeout.
  defp connect(channel, deadline) do
    case Mint.connect(channel, transport_opts: [timeout: max(deadline - now(), 1)]) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        Process.sleep(min(@retry_after, max(deadline - now(), 0)))

        if now() < deadline,
          do: connect(channel, deadline),
          else: {:error, "Error when opening connection: :timeout"}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
