defmodule Gofer.Grpc.Connection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  The adapter ties a connection to the process that opens it, and makes that process ignore
  requests to stop. So the connection gets an owner of its own, which closes it after the call
  and also when the caller is stopped at any point.
  """

  alias Gofer.Grpc.Adapter

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_100
  @retry_after 1_000

  # Closing resets the connection. Each closed connection would keep a local port for a minute
  # otherwise, and many calls would use them up.
  @close_with_reset {true, 0}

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

    %GRPC.Channel{adapter: Adapter, scheme: "http", host: host, port: String.to_integer(port)}
  end

  defp own_connection(channel, caller) do
    monitor = Process.monitor(caller)
    result = connect(channel, monitor, now() + @connect_timeout)
    send(caller, {self(), result})

    with {:ok, _channel} <- result do
      receive do
        :close -> :ok
        {:DOWN, ^monitor, :process, ^caller, _reason} -> :ok
      end

      # Also ends the connection, which is linked to this process
      exit(:shutdown)
    end
  end

  # The adapter itself must not retry: it would also replace a connection that was dropped, and
  # the call that was sent in between would wait for its whole timeout.
  defp connect(channel, monitor, deadline) do
    transport_opts = [timeout: max(deadline - now(), 1), linger: @close_with_reset]

    case Adapter.connect(channel, transport_opts: transport_opts) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        receive do
          {:DOWN, ^monitor, :process, _caller, _reason} -> exit(:shutdown)
        after
          min(@retry_after, max(deadline - now(), 0)) -> :ok
        end

        if now() < deadline, do: connect(channel, monitor, deadline), else: {:error, :timeout}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
