defmodule Audit.PageTokensTest do
  @moduledoc """
  A page token is made by one instance of the service and may be read by another one, which can
  run another version. Erlang writes the same token in more than one way.
  """
  use Support.DataCase

  alias InternalApi.Audit.{AuditService, PaginatedListRequest}

  @operation "0f9e4e0b-7c0c-4b9e-9f53-2d6f3a1c5b77"

  # All of them point to the event 900002, at 2018-04-03 11:17:39 UTC
  @tokens [
    {"Erlang 24, with id",
     "g3QAAAADZAACaWRiAA27omQADG9wZXJhdGlvbl9pZG0AAAAkMGY5ZTRlMGItN2MwYy00YjllLTlmNTMtMmQ2ZjNhMWM1Yjc3ZAAJdGltZXN0YW1wdAAAAA1kAApfX3N0cnVjdF9fZAAPRWxpeGlyLkRhdGVUaW1lZAAIY2FsZW5kYXJkABNFbGl4aXIuQ2FsZW5kYXIuSVNPZAADZGF5YQNkAARob3VyYQtkAAttaWNyb3NlY29uZGgCYQBhAGQABm1pbnV0ZWERZAAFbW9udGhhBGQABnNlY29uZGEnZAAKc3RkX29mZnNldGEAZAAJdGltZV96b25lbQAAAAdFdGMvVVRDZAAKdXRjX29mZnNldGEAZAAEeWVhcmIAAAfiZAAJem9uZV9hYmJybQAAAANVVEM="},
    {"Erlang 24, without id",
     "g3QAAAACZAAMb3BlcmF0aW9uX2lkbQAAACQwZjllNGUwYi03YzBjLTRiOWUtOWY1My0yZDZmM2ExYzViNzdkAAl0aW1lc3RhbXB0AAAADWQACl9fc3RydWN0X19kAA9FbGl4aXIuRGF0ZVRpbWVkAAhjYWxlbmRhcmQAE0VsaXhpci5DYWxlbmRhci5JU09kAANkYXlhA2QABGhvdXJhC2QAC21pY3Jvc2Vjb25kaAJhAGEAZAAGbWludXRlYRFkAAVtb250aGEEZAAGc2Vjb25kYSdkAApzdGRfb2Zmc2V0YQBkAAl0aW1lX3pvbmVtAAAAB0V0Yy9VVENkAAp1dGNfb2Zmc2V0YQBkAAR5ZWFyYgAAB-JkAAl6b25lX2FiYnJtAAAAA1VUQw=="},
    {"Erlang 28, with id",
     "g3QAAAADdwJpZGIADbuidwl0aW1lc3RhbXB0AAAADXcLbWljcm9zZWNvbmRoAmEAYQB3BnNlY29uZGEndwhjYWxlbmRhcncTRWxpeGlyLkNhbGVuZGFyLklTT3cFbW9udGhhBHcKX19zdHJ1Y3RfX3cPRWxpeGlyLkRhdGVUaW1ldwNkYXlhA3cEeWVhcmIAAAfidwZtaW51dGVhEXcEaG91cmELdwl0aW1lX3pvbmVtAAAAB0V0Yy9VVEN3CXpvbmVfYWJicm0AAAADVVRDdwp1dGNfb2Zmc2V0YQB3CnN0ZF9vZmZzZXRhAHcMb3BlcmF0aW9uX2lkbQAAACQwZjllNGUwYi03YzBjLTRiOWUtOWY1My0yZDZmM2ExYzViNzc="},
    {"Erlang 28, without id",
     "g3QAAAACdwl0aW1lc3RhbXB0AAAADXcLbWljcm9zZWNvbmRoAmEAYQB3BnNlY29uZGEndwhjYWxlbmRhcncTRWxpeGlyLkNhbGVuZGFyLklTT3cFbW9udGhhBHcKX19zdHJ1Y3RfX3cPRWxpeGlyLkRhdGVUaW1ldwNkYXlhA3cEeWVhcmIAAAfidwZtaW51dGVhEXcEaG91cmELdwl0aW1lX3pvbmVtAAAAB0V0Yy9VVEN3CXpvbmVfYWJicm0AAAADVVRDdwp1dGNfb2Zmc2V0YQB3CnN0ZF9vZmZzZXRhAHcMb3BlcmF0aW9uX2lkbQAAACQwZjllNGUwYi03YzBjLTRiOWUtOWY1My0yZDZmM2ExYzViNzc="}
  ]

  # The event of the token, one more of the same operation, one of the same second, and its
  # neighbours in time
  @events [
    {900_001, "2018-04-03T11:17:38Z", "older"},
    {900_002, "2018-04-03T11:17:39Z", @operation},
    {900_003, "2018-04-03T11:17:39Z", @operation},
    {900_004, "2018-04-03T11:17:39Z", "1-later-operation"},
    {900_005, "2018-04-03T11:17:40Z", "newer"}
  ]

  setup do
    org_id = Ecto.UUID.generate()

    for {id, time, operation} <- @events do
      {:ok, timestamp, 0} = DateTime.from_iso8601(time)

      Repo.insert!(%Audit.Event{
        id: id,
        org_id: org_id,
        timestamp: timestamp,
        operation_id: operation,
        resource_name: "#{id}",
        resource: 6,
        operation: 0,
        medium: 0,
        metadata: %{}
      })
    end

    {:ok, org_id: org_id}
  end

  for {name, token} <- @tokens do
    test "a token from #{name}", %{org_id: org_id} do
      # Without the id, the events of the operation itself are repeated, so none is lost
      {next, previous} =
        if unquote(name) =~ "without id",
          do: {[900_003, 900_002, 900_001], [900_005, 900_004, 900_003, 900_002]},
          else: {[900_001], [900_005, 900_004, 900_003]}

      assert page(org_id, unquote(token), :NEXT) == next
      assert page(org_id, unquote(token), :PREVIOUS) == previous
    end
  end

  defp page(org_id, token, direction) do
    request = %PaginatedListRequest{
      org_id: org_id,
      page_size: 10,
      page_token: token,
      direction: direction
    }

    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    {:ok, response} = AuditService.Stub.paginated_list(channel, request)
    Enum.map(response.events, &String.to_integer(&1.resource_name))
  end
end
