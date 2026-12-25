defmodule Projecthub.Util.GRPC.ExceptionLog do
  @moduledoc """
  One log entry for each exception, and none for a call that is refused.

  `GRPC.Telemetry` logs what a call raises. The server would log that again, and each refused
  call too, so `log_again?/1` turns its log off. It is the only one that logs a reply that can't
  be written, so that is done here.
  """

  require Logger

  @reply_failed [:grpc, :server, :rpc, :send_error]

  def attach, do: :telemetry.attach(__MODULE__, @reply_failed, &__MODULE__.reply_failed/4, nil)

  # The `exception_log_filter` of the server
  def log_again?(_exception), do: false

  def reply_failed(_event, _measurements, %{reason: %GRPC.RPCError{}}, _config), do: :ok

  def reply_failed(_event, _measurements, failure, _config) do
    Logger.error(Exception.format(failure.kind, failure.reason, failure.stacktrace))
  end
end
