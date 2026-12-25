defmodule Notifications.Grpc.Connection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  `GRPC.Stub.connect/2` is made for long-lived, shared connections: opening and closing one
  costs time in every process of the VM. This connection comes directly from the adapter. The
  adapter doesn't tie it to the caller, so a process of its own closes it after the call, and
  also when the caller is stopped at any point.
  """

  alias GRPC.Client.Adapters.Gun

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 1_000

  @doc """
  Raises if there is no connection. The answer of a service and no answer at all must not look
  the same: an event is tried again only if its handler raises.
  """
  def with_channel!(endpoint, callback) do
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
        no_connection!(endpoint, reason)

      {:DOWN, ^monitor, :process, ^owner, reason} ->
        no_connection!(endpoint, reason)
    end
  end

  defp no_connection!(endpoint, reason),
    do: raise("Error when opening connection to #{endpoint}: #{inspect(reason)}")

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
  # address where nobody answers, whose socket would stay until the system gives up. A service
  # that accepts the connection has the whole timeout of the call for its first frame.
  defp connect(channel, monitor, deadline) do
    options = [
      retry: 0,
      connect_timeout: max(deadline - now(), 1),
      http2_opts: %{preface_timeout: :infinity}
    ]

    case Gun.connect(channel, options) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, reason} ->
        receive do
          {:DOWN, ^monitor, :process, _caller, _reason} -> exit(:normal)
        after
          min(@retry_after, max(deadline - now(), 0)) -> :ok
        end

        if now() < deadline, do: connect(channel, monitor, deadline), else: {:error, reason}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
