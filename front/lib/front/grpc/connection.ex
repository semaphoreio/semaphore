defmodule Front.Grpc.Connection do
  @moduledoc """
  Opens the connection for a call to another service. Every call uses one of its own.

  The adapter links the processes of a connection to the process that opens it, and changes how
  that one handles exits. The callers here are tasks that are stopped when their time is over, and
  requests of visitors who may leave. So the connection has an owner, which ends with the caller,
  and a call on it runs in a process that ends with the owner.
  """

  @behaviour GRPC.Client.Interceptor

  alias Front.Grpc.{Adapter, Messages}

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 500

  # A service that accepts the connection has to send its first frame within this time. If it hangs,
  # every call would otherwise wait for its own timeout, which is longer.
  @first_frame_timeout 5_000

  # Closing sends a reset, so the local port is free at once. After a normal close it can't be
  # used for a minute, and there are only some 28,000 of them for the calls to one service.
  @socket_options [linger: {true, 0}]

  @connection_lost {:error,
                    GRPC.RPCError.exception(
                      GRPC.Status.unavailable(),
                      "the connection is closed"
                    )}

  @doc """
  Returns the channel, for as many calls as the caller makes. It is closed when the caller ends.
  """
  def connect(endpoint) do
    [host, port] = String.split(endpoint, ":")

    channel = %GRPC.Channel{
      adapter: Adapter,
      codec: Messages,
      scheme: "http",
      host: host,
      port: String.to_integer(port)
    }

    caller = self()
    {owner, monitor} = spawn_monitor(fn -> own(channel, caller) end)

    receive do
      {^owner, {:ok, channel}} ->
        Process.demonitor(monitor, [:flush])
        {:ok, %{channel | interceptors: [{__MODULE__, owner}]}}

      {^owner, error} ->
        Process.demonitor(monitor, [:flush])
        error

      {:DOWN, ^monitor, :process, ^owner, reason} ->
        connection_error(reason)
    end
  end

  @doc "Closes the connection before the caller ends."
  def disconnect(channel = %GRPC.Channel{interceptors: [{__MODULE__, owner}]}) do
    send(owner, {__MODULE__, :disconnect})
    {:ok, channel}
  end

  @impl true
  def init(owner), do: owner

  @impl true
  def call(stream, request, next, owner) do
    caller = self()

    {pid, monitor} =
      spawn_monitor(fn ->
        Process.link(owner)
        send(caller, {self(), run(next, stream, request)})
        # Also ends the process that received the answer
        exit(:shutdown)
      end)

    receive do
      {^pid, {:returned, result}} ->
        Process.demonitor(monitor, [:flush])
        result

      {^pid, {:raised, error, stacktrace}} ->
        Process.demonitor(monitor, [:flush])
        reraise error, stacktrace

      {:DOWN, ^monitor, :process, ^pid, _reason} ->
        @connection_lost
    end
  end

  defp run(next, stream, request) do
    {:returned, next.(stream, request)}
  rescue
    error -> {:raised, error, __STACKTRACE__}
  catch
    # The adapter exits when the connection ended before the call.
    :exit, _reason -> {:returned, @connection_lost}
  end

  defp own(channel, caller) do
    monitor = Process.monitor(caller)

    case open(channel, now() + @connect_timeout, monitor) do
      {:ok, channel} ->
        Process.send_after(self(), {__MODULE__, :check_first_frame}, @first_frame_timeout)
        send(caller, {self(), {:ok, channel}})
        wait_for_end(monitor, channel)
        Adapter.disconnect(channel)

      error ->
        send(caller, {self(), error})
    end

    # Also ends a call that is still running
    exit(:shutdown)
  end

  defp wait_for_end(monitor, channel) do
    receive do
      {:DOWN, ^monitor, :process, _pid, _reason} -> :ok
      {__MODULE__, :disconnect} -> :ok
      {__MODULE__, :check_first_frame} -> silent?(channel) || wait_for_end(monitor, channel)
      _exit_of_a_call_or_of_the_connection -> wait_for_end(monitor, channel)
    end
  end

  defp silent?(channel) do
    %{conn: conn} = :sys.get_state(channel.adapter_payload.conn_pid)
    Mint.HTTP2.handshaking?(conn)
  catch
    # The connection is busy, so the service has sent something, or it has ended.
    :exit, _reason -> false
  end

  # The adapter itself must not retry: it would also replace a connection that was dropped, and
  # the call that was sent in between would wait for its whole timeout.
  defp open(channel, deadline, monitor) do
    options = [{:timeout, max(deadline - now(), 1)} | @socket_options]

    case Adapter.connect(channel, transport_opts: options) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        receive do
          {:DOWN, ^monitor, :process, _pid, _reason} -> exit(:shutdown)
        after
          min(@retry_after, max(deadline - now(), 0)) -> :ok
        end

        if now() < deadline,
          do: open(channel, deadline, monitor),
          else: connection_error(:timeout)
    end
  end

  defp connection_error(reason),
    do: {:error, "Error when opening connection: #{inspect(reason)}"}

  defp now, do: System.monotonic_time(:millisecond)
end
