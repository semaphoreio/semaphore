defmodule Projecthub.GrpcConnection do
  @moduledoc """
  Opens a gRPC connection for the calling process and closes it when that process ends.

  The gRPC library keeps a connection open until somebody closes it. A request can end
  with an answer, with an error, or because the client hung up, so a separate process
  watches the caller.
  """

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

  defp own(endpoint, caller, ref) do
    monitor = Process.monitor(caller)
    result = GRPC.Stub.connect(endpoint)
    send(caller, {ref, result})

    with {:ok, channel} <- result do
      receive do
        {:DOWN, ^monitor, :process, _caller, _reason} -> disconnect(channel)
      end
    end
  end

  defp disconnect(channel) do
    GRPC.Stub.disconnect(channel)
  catch
    # The caller has closed it already.
    :exit, _reason -> :ok
  end
end
