defmodule RepositoryHub.SentryEventFilter do
  @moduledoc """
  Removes runtime values from exceptions before they are sent to Sentry.

  Exception messages and the arguments in a stacktrace can contain the data that was
  being handled, such as access tokens. The full exception is in the service logs,
  under the request_id from the event.
  """

  @redacted "The message is only in the service logs. Search them by request_id."

  def before_send(%Sentry.Event{exception: [_ | _] = exceptions} = event) do
    types = Enum.map_join(exceptions, ", ", & &1.type)

    %{
      event
      | message: "(#{types}) #{@redacted}",
        exception: Enum.map(exceptions, &%{&1 | value: @redacted}),
        stacktrace: Map.update!(event.stacktrace, :frames, &remove_arguments/1)
    }
  end

  def before_send(event), do: event

  defp remove_arguments(frames), do: Enum.map(frames, &%{&1 | vars: %{}})
end
