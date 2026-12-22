defmodule BranchHub.SentryFilter do
  @moduledoc """
  Keeps an exception of a gRPC call from being reported twice. `Sentry.Grpc` reports it where it
  is raised, and the server then logs it wrapped in a `ReportException`.
  """

  @behaviour Sentry.EventFilter

  @impl true
  def exclude_exception?(%GRPC.Server.Adapters.ReportException{}, :logger), do: true
  def exclude_exception?(_exception, _source), do: false
end
