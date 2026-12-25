defmodule RepositoryHub.GrpcConnection do
  @moduledoc """
  Opens a gRPC connection for one call. It is closed by `disconnect/1`, or when the process
  that asked for it ends.

  `GRPC.Stub.connect/2` is made for long-lived, shared connections. This connection comes
  directly from the adapter, which doesn't tie it to the caller, so a process of its own
  watches the caller and closes the connection after it, also when the caller is killed.
  """

  alias GRPC.Client.Adapters.Gun

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 1_000

  @spec connect(String.t(), interceptors: [module() | {module(), any()}]) ::
          {:ok, GRPC.Channel.t()} | {:error, any()}
  def connect(endpoint, opts \\ []) do
    channel = new_channel(endpoint, Keyword.get(opts, :interceptors, []))
    caller = self()
    {owner, monitor} = spawn_monitor(fn -> own_connection(channel, caller) end)

    receive do
      {^owner, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, :process, ^owner, reason} ->
        {:error, reason}
    end
  end

  def disconnect(channel), do: Gun.disconnect(channel)

  defp new_channel(endpoint, interceptors) do
    [host, port] = String.split(endpoint, ":")

    interceptors =
      Enum.map(interceptors, fn
        {interceptor, opts} -> {interceptor, interceptor.init(opts)}
        interceptor -> {interceptor, interceptor.init([])}
      end)

    %GRPC.Channel{
      adapter: Gun,
      scheme: "http",
      host: host,
      port: String.to_integer(port),
      interceptors: interceptors
    }
  end

  defp own_connection(channel, caller) do
    caller_monitor = Process.monitor(caller)

    case connect(channel, caller_monitor, now() + @connect_timeout) do
      {:ok, %{adapter_payload: %{conn_pid: connection}} = channel} ->
        connection_monitor = Process.monitor(connection)
        send(caller, {self(), {:ok, channel}})

        receive do
          # The exit also ends the process that waits for the answer of an unfinished call.
          {:DOWN, ^caller_monitor, :process, _pid, _reason} -> Process.exit(connection, :shutdown)
          {:DOWN, ^connection_monitor, :process, _pid, _reason} -> :ok
        end

      error ->
        send(caller, {self(), error})
    end
  end

  # The adapter must not retry: it would also replace a connection that was dropped, and the
  # call that was sent in between would wait for its whole timeout. The time limit is for an
  # address where nobody answers, whose socket would stay until the system gives up.
  defp connect(channel, caller_monitor, deadline) do
    case Gun.connect(channel, retry: 0, connect_timeout: max(deadline - now(), 1)) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        receive do
          {:DOWN, ^caller_monitor, :process, _pid, _reason} -> exit(:normal)
        after
          min(@retry_after, max(deadline - now(), 0)) -> :ok
        end

        if now() < deadline,
          do: connect(channel, caller_monitor, deadline),
          else: {:error, :timeout}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
