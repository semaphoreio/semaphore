defmodule Secrethub.Grpc.Connection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  The call runs in a process of its own. The adapter links the processes of the connection and
  of the answer to the one that calls, and changes how that one handles exits. This must not
  happen to a request, a consumer or a cache.
  """

  alias Secrethub.Grpc.Adapter

  # A service that doesn't accept connections is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 500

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
      {:error, :timeout} -> raise "No connection to #{endpoint}"
      result -> result
    end
  end

  # A caller that is stopped must not leave its connection behind.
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
    callback.(channel)
  catch
    # The adapter exits when the connection ended before the call.
    :exit, _reason -> {:error, GRPC.RPCError.exception(:internal, "the connection is closed")}
  after
    Adapter.disconnect(channel)
  end

  defp new_channel(endpoint) do
    [host, port] = String.split(endpoint, ":")

    %GRPC.Channel{adapter: Adapter, scheme: "http", host: host, port: String.to_integer(port)}
  end

  # The adapter itself must not retry: it would also replace a connection that was dropped, and
  # the call that was sent in between would wait for its whole timeout.
  defp connect(channel, deadline) do
    case Adapter.connect(channel, transport_opts: [timeout: max(deadline - now(), 1)]) do
      {:ok, channel} ->
        {:ok, channel}

      {:error, _reason} ->
        Process.sleep(min(@retry_after, max(deadline - now(), 0)))
        if now() < deadline, do: connect(channel, deadline), else: {:error, :timeout}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
