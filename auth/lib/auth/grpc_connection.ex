defmodule Auth.GrpcConnection do
  @moduledoc """
  Opens a gRPC connection for one call and closes it after the call.

  The connection is linked to the calling process, so it also ends when that
  process is stopped in the middle of a call. A crash of the connection takes
  the caller down too: call this only from a process that is allowed to fail.
  """

  alias GRPC.Client.Connection

  @connect_timeout 5_000

  def with_channel(endpoint, callback) do
    name = make_ref()

    with {:ok, connection} <- Connection.start_link(endpoint, name: name) do
      try do
        with :ok <- Connection.await_ready(name, @connect_timeout),
             {:ok, channel} <- Connection.get_channel(name) do
          callback.(channel)
        end
      after
        close(connection)
      end
    end
  end

  # An exit signal from the parent ends the connection at any stage, also while it is still
  # being opened, and doesn't make the caller wait for it.
  defp close(connection) do
    Process.unlink(connection)
    Process.exit(connection, :shutdown)
  end
end
