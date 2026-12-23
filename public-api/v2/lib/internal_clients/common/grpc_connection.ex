defmodule InternalClients.Common.GrpcConnection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  `GRPC.Stub.connect/2` is made for long-lived, shared connections: opening and closing one
  costs time in every process of the VM. This connection comes directly from the adapter. The
  adapter doesn't tie it to the caller, so a process of its own closes it after the call, and
  also when the caller is stopped at any point.
  """

  alias GRPC.Client.Adapters.Gun

  # A backend that doesn't accept connections is tried again until this time is over. Most
  # callers stop waiting after 5 seconds, and their own limit should come first.
  @connect_timeout 5_100
  @retry_after 1_000

  @doc "Like with_channel/2, for callers that treat a failed connection as a crash."
  def with_channel!(endpoint, callback) do
    {:ok, result} = with_channel(endpoint, &{:ok, callback.(&1)})
    result
  end

  @doc "Returns what the callback returns, or `{:error, reason}` without a connection."
  def with_channel(endpoint, callback) do
    channel = new_channel(endpoint)
    caller = self()
    {owner, monitor} = spawn_monitor(fn -> own_connection(channel, caller) end)

    receive do
      {^owner, {:ok, channel}} ->
        try do
          callback.(channel)
        after
          Process.demonitor(monitor, [:flush])
          send(owner, :close)
        end

      {^owner, {:error, reason}} ->
        Process.demonitor(monitor, [:flush])
        {:error, reason}

      {:DOWN, ^monitor, :process, ^owner, reason} ->
        {:error, reason}
    end
  end

  defp new_channel(endpoint) do
    [host, port] = String.split(endpoint, ":")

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
