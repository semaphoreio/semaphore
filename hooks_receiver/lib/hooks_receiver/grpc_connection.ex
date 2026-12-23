defmodule HooksReceiver.GRPCConnection do
  @moduledoc """
  Opens a gRPC connection for a single call.

  `GRPC.Stub.connect/2` is made for long-lived, shared connections: opening or closing one costs
  time in every process of the VM. This connection comes directly from the adapter. The adapter
  doesn't tie it to the caller, so a separate process owns it. That process closes it after the
  call, and also when the caller is killed at any point, even while it is still connecting.
  """

  alias GRPC.Client.Adapters.Gun

  @doc """
  Calls the function with a connected channel.

  Returns `{:ok, result of the function}`, or `{:error, reason}` when it can't connect.
  """
  @spec with_channel(String.t(), (GRPC.Channel.t() -> result)) :: {:ok, result} | {:error, any()}
        when result: any()
  def with_channel(url, fun) do
    channel = new_channel(url)
    caller = self()
    {owner, monitor} = spawn_monitor(fn -> own_connection(channel, caller) end)

    receive do
      {^owner, {:ok, channel}} ->
        try do
          {:ok, fun.(channel)}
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

  defp new_channel(url) do
    [host, port] = String.split(url, ":")

    %GRPC.Channel{adapter: Gun, scheme: "http", host: host, port: String.to_integer(port)}
  end

  defp own_connection(channel, caller) do
    monitor = Process.monitor(caller)
    result = Gun.connect(channel, [])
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
end
