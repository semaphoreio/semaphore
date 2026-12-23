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
    result = endpoint |> channel() |> Gun.connect([])
    send(caller, {ref, result})

    with {:ok, channel} <- result do
      receive do
        {:DOWN, ^monitor, :process, _caller, _reason} -> disconnect(channel)
      end
    end
  end

  defp channel(endpoint) do
    [host, port] = String.split(endpoint, ":")

    %GRPC.Channel{host: host, port: String.to_integer(port), scheme: "http", adapter: Gun}
  end
end
