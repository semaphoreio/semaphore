defmodule RepositoryHub.Server.SentryInterceptor do
  @behaviour GRPC.ServerInterceptor
  require Logger

  @original_exception_key {__MODULE__, :original_exception}

  @doc """
  Remembers the exception behind the generic error that the caller gets, so that the
  interceptor reports it instead of the generic error.
  """
  def put_original_exception(exception, stacktrace) do
    Process.put(@original_exception_key, {exception, stacktrace})
  end

  def init(opts \\ []) do
    opts
  end

  def call(request, stream, next, opts) do
    next.(request, stream)
  rescue
    e in GRPC.RPCError ->
      original_exception = Process.delete(@original_exception_key)

      if capture_status?(e.status, opts) and not ignored_message?(e.message, opts) do
        metadata = fetch_metadata(status: GRPC.Status.code_name(e.status))

        Task.Supervisor.start_child(RepositoryHub.SentryEventSupervisor, fn ->
          report(e, original_exception, metadata)
        end)
      end

      reraise(e, __STACKTRACE__)

    e ->
      metadata = fetch_metadata()

      Task.Supervisor.start_child(RepositoryHub.SentryEventSupervisor, fn ->
        Sentry.capture_exception(e, stacktrace: __STACKTRACE__, extra: metadata)
      end)

      reraise(e, __STACKTRACE__)
  end

  defp report(error, nil, metadata) do
    Sentry.capture_message(error.message, extra: metadata)
  end

  defp report(_error, {exception, stacktrace}, metadata) do
    Sentry.capture_exception(exception, stacktrace: stacktrace, extra: metadata)
  end

  defp fetch_metadata(defaults \\ []) do
    metadata = Logger.metadata()
    request_id = Keyword.get(metadata, :request_id, "")

    defaults
    |> Keyword.merge(metadata)
    |> Keyword.put_new(:request_id, request_id)
    |> Enum.into(%{})
  end

  defp capture_status?(status, opts) do
    default_status_codes = [
      GRPC.Status.internal(),
      GRPC.Status.unavailable()
    ]

    status in Keyword.get(opts, :status_codes_to_capture, default_status_codes)
  end

  defp ignored_message?(message, opts) do
    message in Keyword.get(opts, :messages_to_ignore, [])
  end
end
