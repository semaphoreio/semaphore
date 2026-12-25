defmodule Scheduler.Grpc.Connection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  The call runs in a process of its own. The adapter links the processes of the connection and
  of the answer to the one that calls, and changes how that one handles exits, which must not
  happen to a scheduled task.
  """

  alias GRPC.Client.Adapters.Mint

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 500

  @unavailable GRPC.Status.unavailable()
  @connection_lost {:error,
                    GRPC.RPCError.exception(GRPC.Status.internal(), ":stream_error: :closed")}
  @failed_at {__MODULE__, :failed_at}
  @call_ended [:grpc, :client, :rpc, :stop]

  @doc """
  Has to be called once, before the first call. It keeps where a call failed: on the way there
  and back, or `:remote`, which means that the service answered with an error.
  """
  def attach, do: :telemetry.attach(__MODULE__, @call_ended, &__MODULE__.call_ended/4, nil)

  # Runs in the process of the call
  def call_ended(_event, _measurements, call, _config),
    do: Process.put(@failed_at, call[:failure_stage])

  @doc """
  Returns what the callback returns, or `{:error, :timeout}` if there is no connection.
  """
  def with_channel(endpoint, callback) do
    caller = self()

    {pid, monitor} =
      spawn_monitor(fn ->
        end_with(caller)
        send(caller, {self(), run(endpoint, callback)})
        # Also ends the processes that are linked to this one
        exit(:shutdown)
      end)

    receive do
      {^pid, {:returned, result}} ->
        Process.demonitor(monitor, [:flush])
        result

      {^pid, {:raised, error, stacktrace}} ->
        Process.demonitor(monitor, [:flush])
        reraise error, stacktrace

      {:DOWN, ^monitor, :process, ^pid, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Like `with_channel/2`, but raises if there is no connection.
  """
  def with_channel!(endpoint, callback) do
    case with_channel(endpoint, callback) do
      no_connection = {:error, :timeout} -> raise MatchError, term: no_connection
      result -> result
    end
  end

  # A caller that takes too long is killed, and its connection has to end with it.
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

  defp run(endpoint, callback) do
    case connect(new_channel(endpoint), now() + @connect_timeout) do
      {:ok, channel} -> {:returned, call(channel, callback)}
      error -> {:returned, error}
    end
  rescue
    error -> {:raised, error, __STACKTRACE__}
  end

  defp call(channel, callback) do
    channel |> callback.() |> tell_lost_connection()
  catch
    # The adapter exits when the connection ended before the call.
    :exit, _reason -> @connection_lost
  after
    Mint.disconnect(channel)
  end

  # The adapter gives a lost connection the status with which a service says "try again later".
  defp tell_lost_connection(answer = {:error, %GRPC.RPCError{status: @unavailable}}) do
    if Process.get(@failed_at) == :remote, do: answer, else: @connection_lost
  end

  defp tell_lost_connection(answer), do: answer

  defp new_channel(endpoint) do
    [host, port] = String.split(endpoint, ":")

    %GRPC.Channel{adapter: Mint, scheme: "http", host: host, port: String.to_integer(port)}
  end

  # The adapter itself must not retry: it would also replace a connection that was dropped, and
  # the call that was sent in between would wait for its whole timeout.
  defp connect(channel, deadline) do
    case Mint.connect(channel, transport_opts: [timeout: max(deadline - now(), 1)]) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        Process.sleep(min(@retry_after, max(deadline - now(), 0)))

        if now() < deadline,
          do: connect(channel, deadline),
          else: {:error, :timeout}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
