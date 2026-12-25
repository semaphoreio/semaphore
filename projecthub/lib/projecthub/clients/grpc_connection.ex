defmodule Projecthub.GrpcConnection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  A process of its own has the connection and makes the call. The adapter links the connection
  to the process that opens it, and changes how that process handles exits, which must not
  happen to the callers: some of them live long, or run in a transaction or a cache.
  """

  alias Projecthub.GrpcAdapter

  @behaviour GRPC.Client.Interceptor

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 500

  # Closing sends a reset, so the local port is free at once. After a normal close it can't be
  # used for a minute, and there are only some 28,000 of them for the calls to one service.
  @socket_options [linger: {true, 0}]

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

  @impl true
  def init(opts), do: opts

  # The last step of a call: hands it over to the process that has the connection.
  @impl true
  def call(stream, request, next, owner) do
    monitor = Process.monitor(owner)
    send(owner, {:call, self(), monitor, fn channel -> next.(%{stream | channel: channel}, request) end})

    receive do
      {^monitor, {:returned, result}} ->
        Process.demonitor(monitor, [:flush])
        result

      {^monitor, {:raised, exception, stacktrace}} ->
        Process.demonitor(monitor, [:flush])
        reraise exception, stacktrace

      {:DOWN, ^monitor, :process, ^owner, _reason} ->
        connection_closed()
    end
  end

  defp new_channel(endpoint, interceptors) do
    [host, port] = String.split(endpoint, ":")

    interceptors =
      Enum.map(interceptors, fn
        {interceptor, opts} -> {interceptor, interceptor.init(opts)}
        interceptor -> {interceptor, interceptor.init([])}
      end)

    %GRPC.Channel{
      adapter: GrpcAdapter,
      scheme: "http",
      host: host,
      port: String.to_integer(port),
      interceptors: interceptors
    }
  end

  defp own_connection(channel, caller) do
    end_with(caller)

    case open(channel, now() + @connect_timeout) do
      {:ok, channel} ->
        send(caller, {self(), {:ok, without_connection(channel)}})
        make_call(channel)

      error ->
        send(caller, {self(), error})
    end
  end

  # The caller only knows this process. The first interceptor is the one closest to the adapter.
  defp without_connection(channel),
    do: %{channel | adapter_payload: %{}, interceptors: [{__MODULE__, self()} | channel.interceptors]}

  defp make_call(channel) do
    receive do
      {:call, from, ref, call} -> send(from, {ref, run(call, channel)})
    end

    GrpcAdapter.disconnect(channel)
    # Also ends the processes of the adapter that are linked to this one
    exit(:shutdown)
  end

  defp run(call, channel) do
    {:returned, call.(channel)}
  rescue
    exception -> {:raised, exception, __STACKTRACE__}
  catch
    # The adapter exits when the connection ended before the call
    :exit, _reason -> {:returned, connection_closed()}
  end

  # The adapter itself must not retry: it would also replace a connection that was dropped, and
  # the call that was sent in between would wait for its whole timeout.
  defp open(channel, deadline) do
    options = [{:timeout, max(deadline - now(), 1)} | @socket_options]

    case GrpcAdapter.connect(channel, transport_opts: options) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        Process.sleep(min(@retry_after, max(deadline - now(), 0)))

        if now() < deadline,
          do: open(channel, deadline),
          else: {:error, :timeout}
    end
  end

  # Callers can be killed, and the connection has to end with them.
  defp end_with(caller) do
    owner = self()

    spawn(fn ->
      owner_monitor = Process.monitor(owner)
      caller_monitor = Process.monitor(caller)

      receive do
        {:DOWN, ^caller_monitor, :process, _pid, _reason} -> Process.exit(owner, :kill)
        {:DOWN, ^owner_monitor, :process, _pid, _reason} -> :ok
      end
    end)
  end

  defp connection_closed,
    do: {:error, GRPC.RPCError.exception(GRPC.Status.unavailable(), "the connection is closed")}

  defp now, do: System.monotonic_time(:millisecond)
end
