defmodule HooksProcessor.Clients.GrpcConnection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  The adapter doesn't tie a connection to the process that asked for it, so a process of its own
  closes it after the call, and also when the caller is stopped at any point.
  """

  alias GRPC.Client.Adapters.Gun

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 1_000

  @doc """
  Returns the result of the callback, and raises when there is no connection.
  """
  def with_channel(url, callback) do
    channel = new_channel(url)
    caller = self()
    {owner, monitor} = spawn_monitor(fn -> own_connection(channel, caller) end)

    result =
      receive do
        {^owner, result} -> result
        {:DOWN, ^monitor, :process, ^owner, reason} -> {:error, reason}
      end

    try do
      {:ok, channel} = result
      callback.(channel)
    after
      Process.demonitor(monitor, [:flush])
      send(owner, :close)
    end
  end

  defp new_channel(url) do
    [host, port] = String.split(url, ":")

    %GRPC.Channel{adapter: Gun, scheme: "http", host: host, port: String.to_integer(port)}
  end

  defp own_connection(channel, caller) do
    monitor = Process.monitor(caller)
    result = connect(channel, monitor, now() + @connect_timeout)
    send(caller, {self(), result})

    with {:ok, channel} <- result do
      receive do
        :close ->
          Gun.disconnect(channel)

        # The exit also ends the process that waits for the answer of an unfinished call.
        {:DOWN, ^monitor, :process, ^caller, _reason} ->
          Process.exit(channel.adapter_payload.conn_pid, :shutdown)
      end
    end
  end

  # The adapter must not retry: it would also replace a connection that was dropped, and the
  # call that was sent in between would wait for its whole timeout. The time limit is for an
  # address where nobody answers, whose socket would stay until the system gives up.
  defp connect(channel, monitor, deadline) do
    case Gun.connect(channel, retry: 0, connect_timeout: max(deadline - now(), 1)) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        receive do
          {:DOWN, ^monitor, :process, _caller, _reason} -> exit(:normal)
        after
          min(@retry_after, max(deadline - now(), 0)) -> :ok
        end

        if now() < deadline, do: connect(channel, monitor, deadline), else: {:error, :timeout}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
