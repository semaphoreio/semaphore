defmodule Audit.KindsOfEventsTest do
  @moduledoc """
  Kinds of events are stored as numbers. A number that moves would give old events another
  meaning, so every number is written down here, with its name in the exported file and in
  the answers of the API.
  """
  use Support.DataCase

  alias InternalApi.Audit.Event
  alias InternalApi.Audit.Event.{Medium, Operation, Resource}

  @resources [
    Project: 0,
    User: 1,
    Workflow: 2,
    Pipeline: 3,
    DebugSession: 4,
    PeriodicScheduler: 5,
    Secret: 6,
    Notification: 7,
    Dashboard: 8,
    Job: 9,
    Artifact: 10,
    Organization: 11,
    SelfHostedAgentType: 12,
    SelfHostedAgent: 13,
    CustomDashboard: 14,
    CustomDashboardItem: 15,
    ProjectInsightsSettings: 16,
    Okta: 17,
    FlakyTests: 18,
    RBACRole: 19,
    ServiceAccount: 20,
    Group: 21
  ]

  @operations [
    Added: 0,
    Removed: 1,
    Modified: 2,
    Started: 3,
    Stopped: 4,
    Promoted: 5,
    Demoted: 6,
    Rebuild: 7,
    Download: 8,
    Disabled: 9
  ]

  @mediums [Web: 0, API: 1, CLI: 2, MCP: 3]

  @enums [
    {Resource, @resources},
    {Operation, @operations},
    {Medium, @mediums},
    {InternalApi.Audit.StreamProvider, [S3: 0]},
    {InternalApi.Audit.StreamStatus, [ACTIVE: 0, PAUSED: 1]},
    {InternalApi.Audit.S3StreamConfig.Type, [USER: 0, INSTANCE_ROLE: 1]},
    {InternalApi.Audit.PaginatedListRequest.Direction, [NEXT: 0, PREVIOUS: 1]},
    {InternalApi.Audit.ListStreamLogsRequest.Direction, [NEXT: 0, PREVIOUS: 1]}
  ]

  setup do
    stub_user()
    stub_feature()
    {:ok, org_id: Ecto.UUID.generate()}
  end

  test "the numbers of the protocol" do
    for {enum, values} <- @enums, {name, number} <- values do
      assert enum.value(name) == number
      assert enum.key(number) == name
    end
  end

  test "each resource, from the message to the table, the file and the answer", %{org_id: org_id} do
    for {name, number} <- @resources,
        do: consume(org_id, resource: name, resource_name: "#{number}")

    assert stored("resource", org_id) == for({_, number} <- @resources, do: [number, "#{number}"])
    assert exported(0, org_id) == names(@resources)
    assert answered(:resource, org_id) == Keyword.keys(@resources)
  end

  test "each operation, from the message to the table, the file and the answer", %{org_id: org_id} do
    for {name, number} <- @operations,
        do: consume(org_id, operation: name, resource_name: "#{number}")

    assert stored("operation", org_id) ==
             for({_, number} <- @operations, do: [number, "#{number}"])

    assert exported(1, org_id) == names(@operations)
    assert answered(:operation, org_id) == Keyword.keys(@operations)
  end

  test "each medium, from the message to the table, the file and the answer", %{org_id: org_id} do
    for {name, number} <- @mediums, do: consume(org_id, medium: name, resource_name: "#{number}")

    assert stored("medium", org_id) == for({_, number} <- @mediums, do: [number, "#{number}"])
    assert exported(2, org_id) == names(@mediums)
    assert answered(:medium, org_id) == Keyword.keys(@mediums)
  end

  # A newer sender may know more kinds. The number is kept until this service knows its name.
  test "a kind without a name is stored and answered as a number, and not exported", %{
    org_id: org_id
  } do
    consume(org_id, resource: 99, operation: 98, medium: 97, resource_name: "new")

    assert stored("resource", org_id) == [[99, "new"]]
    assert stored("operation", org_id) == [[98, "new"]]
    assert stored("medium", org_id) == [[97, "new"]]
    assert answered(:resource, org_id) == [99]
    assert answered(:operation, org_id) == [98]
    assert answered(:medium, org_id) == [97]
    assert_raise FunctionClauseError, fn -> exported(0, org_id) end
  end

  defp consume(org_id, fields) do
    defaults = [
      org_id: org_id,
      user_id: Ecto.UUID.generate(),
      operation_id: Ecto.UUID.generate(),
      timestamp: %Google.Protobuf.Timestamp{seconds: 1_522_754_259},
      metadata: "{}"
    ]

    message = Event |> struct!(Keyword.merge(defaults, fields)) |> Event.encode()
    {:ok, _event} = Audit.Consumer.handle_message(message)
  end

  defp stored(column, org_id) do
    {:ok, org_id} = Ecto.UUID.dump(org_id)

    Repo.query!(
      "SELECT #{column}, resource_name FROM events WHERE org_id = $1 ORDER BY id",
      [org_id]
    ).rows
  end

  defp exported(column, org_id) do
    [_header | rows] =
      org_id |> events() |> Audit.Streamer.FileFormatter.csv() |> String.split("\r\n", trim: true)

    Enum.map(rows, &(&1 |> String.split(",") |> Enum.at(column)))
  end

  # As a caller sees it: encoded by the service and decoded again
  defp answered(field, org_id) do
    for event <- events(org_id) do
      event |> Audit.Api.serialize_event() |> Event.encode() |> Event.decode() |> Map.get(field)
    end
  end

  defp events(org_id), do: %{org_id: org_id} |> Audit.Event.all() |> Enum.sort_by(& &1.id)

  defp names(values), do: Enum.map(values, fn {name, _number} -> Atom.to_string(name) end)
end
