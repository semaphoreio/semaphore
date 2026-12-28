defmodule JobPage.Events do
  def fetch_events(job_id, starting_event) do
    Watchman.benchmark("fetch_events.duration", fn ->
      case JobPage.Api.Loghub.fetch(job_id, starting_event) do
        {:ok, events} ->
          recoded_events = events.events |> recode_events()
          {:ok, %{events | events: recoded_events} |> assign_next()}

        {:error, message} ->
          {:error, message}
      end
    end)
  end

  def raw_events(job_id, starting_event, take) do
    Watchman.benchmark("raw_events.duration", fn ->
      case JobPage.Api.Loghub.fetch(job_id, starting_event) do
        {:ok, events} ->
          events = limit_take(events, take)

          Enum.join([~c'{ "events": [', Enum.join(recode_events(events.events), ","), "] }"], "")

        {:error, message} ->
          %{message: message}
      end
    end)
  end

  def raw_logs(job_id, starting_event, take) do
    Watchman.benchmark("raw_logs.duration", fn ->
      case JobPage.Api.Loghub.fetch(job_id, starting_event) do
        {:ok, events} ->
          events = limit_take(events, take)

          events.events |> map_events(&command_text/1) |> Enum.join("")

        {:error, message} ->
          message
      end
    end)
  end

  defp recode_events(events), do: map_events(events, &Jason.encode!/1)

  # A log can have hundreds of thousands of events. Each one is read and converted in one step,
  # so that the maps of all of them are never in memory at the same time.
  defp map_events(events, convert) do
    {_, events} =
      events
      |> Enum.reduce({0, []}, fn event, {last_timestamp, acc} ->
        Jason.decode(event)
        |> case do
          {:ok, event} ->
            {event["timestamp"], [convert.(event) | acc]}

          {:error, %Jason.DecodeError{data: data, position: position}} ->
            # Add red color to the output, and print the error message
            event = %{
              "timestamp" => last_timestamp,
              "event" => "cmd_output",
              "output" =>
                "\u001b[31mDECODING LOG FAILED[at position: #{position}]: #{data}\u001b[0m\r\n"
            }

            {last_timestamp, [convert.(event) | acc]}
        end
      end)

    events
    |> Enum.reverse()
  end

  defp command_text(event = %{"event" => "cmd_started"}),
    do: "#{Map.fetch!(event, "directive")}\n"

  defp command_text(event = %{"event" => "cmd_output"}), do: Map.fetch!(event, "output")
  defp command_text(_event), do: ""

  defp assign_next(collection) do
    next =
      if collection.final do
        "null"
      else
        collection.last_event
      end

    %{
      events: collection.events,
      next: next
    }
  end

  defp limit_take(collection, 0) do
    %{
      events: collection.events,
      next: next(collection.final, collection.last_event, 0)
    }
  end

  defp limit_take(collection, take) do
    rest = Enum.max([0, Enum.count(collection.events) - take])

    %{
      events: Enum.take(collection.events, take),
      next: next(collection.final, collection.last_event, rest)
    }
  end

  defp next(true, _, 0), do: nil
  defp next(_, last_event, rest), do: last_event - rest
end
