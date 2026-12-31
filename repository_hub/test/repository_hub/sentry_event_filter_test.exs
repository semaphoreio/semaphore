defmodule RepositoryHub.SentryEventFilterTest do
  use ExUnit.Case, async: true

  alias RepositoryHub.SentryEventFilter

  @secret "secret-token"

  test "is configured in the Sentry client" do
    assert Application.fetch_env!(:sentry, :before_send_event) == {SentryEventFilter, :before_send}
  end

  test "keeps the exception type and location, and removes the values" do
    exception = %MatchError{term: %{token: @secret}}
    stacktrace = [{RepositoryHub.Server, :execute, [%{token: @secret}, :action], [file: ~c"server.ex", line: 1]}]

    event =
      exception
      |> Sentry.Event.transform_exception(stacktrace: stacktrace, extra: %{request_id: "123"})
      |> SentryEventFilter.before_send()

    assert [%{type: "MatchError", value: value}] = event.exception
    assert value =~ "logs"
    assert [%{function: "RepositoryHub.Server.execute/2", lineno: 1}] = event.stacktrace.frames
    assert event.extra == %{request_id: "123"}

    refute event |> Sentry.Client.render_event() |> inspect(limit: :infinity) =~ @secret
  end

  test "leaves messages as they are" do
    event = Sentry.Event.create_event(message: "Status delivery guard is unavailable")

    assert SentryEventFilter.before_send(event) == event
  end
end
