defmodule Guard.Grpc.ExceptionLog do
  @moduledoc """
  One log entry for each exception, and none for a call that is refused.

  An exception is logged here, before `GRPC.Telemetry` sees it, and without its stack trace: that
  takes hundreds of kilobytes to format, and when many calls fail at once it would be all the memory.

  The server would log each refused call too, so `log_again?/1` turns its log off. It is the only
  one that logs a reply that can't be written, so that is done here.
  """

  @behaviour GRPC.Server.Interceptor

  require Logger

  @reply_failed [:grpc, :server, :rpc, :send_error]

  def attach, do: :telemetry.attach(__MODULE__, @reply_failed, &__MODULE__.reply_failed/4, nil)

  @impl GRPC.Server.Interceptor
  def init(options), do: options

  @impl GRPC.Server.Interceptor
  def call(request, stream, next, _options) do
    next.(request, stream)
  catch
    kind, reason when not is_struct(reason, GRPC.RPCError) ->
      Logger.error(Exception.format(kind, reason))
      raise GRPC.RPCError, status: :unknown, message: "Internal Server Error"
  end

  # The `exception_log_filter` of the server
  def log_again?(_exception), do: false

  def reply_failed(_event, _measurements, %{reason: %GRPC.RPCError{}}, _config), do: :ok

  def reply_failed(_event, _measurements, failure, _config) do
    Logger.error(Exception.format(failure.kind, failure.reason, failure.stacktrace))
  end
end
