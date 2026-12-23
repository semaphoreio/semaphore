defmodule Auth.SentryClient do
  @moduledoc """
  Sends the error reports. The client of Sentry 8 reads the body of an answer from the
  connection. In hackney 4 the body is part of the answer, so that client fails after each
  report, and Sentry sends the report again.
  """

  @behaviour Sentry.HTTPClient

  # The pool that child_spec/0 starts
  @options [pool: :sentry_pool, protocols: [:http1]]

  @impl true
  defdelegate child_spec(), to: Sentry.HackneyClient

  @impl true
  def post(url, headers, body), do: :hackney.request(:post, url, headers, body, @options)
end
