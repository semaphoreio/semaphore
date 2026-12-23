defmodule Audit.Streamer.FileFormatter do
  alias InternalApi.Audit.Event.{Medium, Resource, Operation}

  def csv(events) do
    events
    |> Enum.map(fn e ->
      %{
        "resource" => name(Resource.key(e.resource)),
        "operation" => name(Operation.key(e.operation)),
        "medium" => name(Medium.key(e.medium)),
        "user_id" => e.user_id,
        "username" => e.username,
        "resource_id" => e.resource_id,
        "resource_name" => e.resource_name,
        "ip_address" => e.ip_address,
        "metadata" => Poison.encode!(e.metadata),
        "timestamp" => e.timestamp
      }
    end)
    |> CSV.encode(
      headers: [
        "resource",
        "operation",
        "medium",
        "user_id",
        "username",
        "resource_id",
        "resource_name",
        "ip_address",
        "metadata",
        "timestamp"
      ]
    )
    |> Enum.join()
  end

  # A kind that this version doesn't know has only a number. No file is written with it, so
  # the events are sent once the kind has a name.
  defp name(kind) when is_atom(kind), do: kind
end
