defmodule Projecthub.GrpcConnection do
  @moduledoc """
  Opens a gRPC connection for the calling process and closes it when that process ends.

  The gRPC library keeps a connection open until somebody closes it. A request can end
  with an answer, with an error, or because the client hung up, so a separate process
  watches the caller.

  `GRPC.Stub.connect/2` publishes a connection to the whole VM, and taking it back makes the
  VM scan every process. That is for connections that live long. These serve one request,
  so the adapter opens them.
  """

  alias GRPC.Client.Adapters.Gun

  # A service that refuses the connection is tried again until this time is over.
  @connect_timeout 5_000
  @retry_after 1_000

  @spec connect(String.t()) :: {:ok, GRPC.Channel.t()} | {:error, any()}
  def connect(endpoint) do
    caller = self()
    ref = make_ref()

    {_owner, monitor} = spawn_monitor(fn -> own(endpoint, caller, ref) end)

    receive do
      {^ref, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, :process, _owner, reason} ->
        {:error, reason}
    end
  end

  @doc "Closes the connection before the calling process ends. Closing it twice does no harm."
  @spec disconnect(GRPC.Channel.t()) :: {:ok, GRPC.Channel.t()}
  def disconnect(channel), do: Gun.disconnect(channel)

  defp own(endpoint, caller, ref) do
    monitor = Process.monitor(caller)
    result = endpoint |> channel() |> open(monitor, now() + @connect_timeout)
    send(caller, {ref, result})

    with {:ok, channel} <- result do
      receive do
        # The exit also ends the process that holds the answer of an unfinished call.
        {:DOWN, ^monitor, :process, _caller, _reason} ->
          Process.exit(channel.adapter_payload.conn_pid, :shutdown)
      end
    end
  end

  # The adapter must not retry: it would also replace a connection that was closed, and the
  # call that was sent in between would wait for its whole time limit. The limit for connecting
  # is for an address where nobody answers, whose socket would stay open for minutes.
  defp open(channel, monitor, deadline) do
    with {:error, _reason} <-
           Gun.connect(channel, retry: 0, connect_timeout: max(deadline - now(), 1)) do
      receive do
        {:DOWN, ^monitor, :process, _caller, _reason} -> exit(:normal)
      after
        min(@retry_after, max(deadline - now(), 0)) -> :ok
      end

      if now() < deadline, do: open(channel, monitor, deadline), else: {:error, :timeout}
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp channel(endpoint) do
    [host, port] = String.split(endpoint, ":")

    %GRPC.Channel{host: host, port: String.to_integer(port), scheme: "http", adapter: Gun}
  end
end
