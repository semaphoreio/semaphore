defmodule Scouter.Grpc.ApiBehaviourTest do
  use Scouter.RepoCase

  import ExUnit.CaptureLog

  alias Grpc.Health.V1.{HealthCheckRequest, HealthCheckResponse}
  alias InternalApi.Scouter.{Context, ListEventsRequest, SignalRequest}
  alias InternalApi.Scouter.ScouterService.Stub

  @moduletag :integration

  setup do
    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    [channel: channel]
  end

  describe "refused signals" do
    test "all validation messages are joined in one error", %{channel: channel} do
      assert {:error, error} = signal(channel, "", %Context{})
      assert error.status == GRPC.Status.invalid_argument()

      assert error.message ==
               "at least one of organization_id, user_id, or project_id must be provided, " <>
                 "event_id can't be blank"
    end

    test "whitespace is blank for the event id and for the context", %{channel: channel} do
      assert {:error, %{status: 3, message: "event_id can't be blank"}} =
               signal(channel, "   ", %Context{user_id: "user"})

      assert {:error,
              %{
                status: 3,
                message:
                  "at least one of organization_id, user_id, or project_id must be provided"
              }} = signal(channel, "event", %Context{user_id: "   "})

      assert Repo.aggregate(Scouter.Storage.Event, :count) == 0
    end

    test "a request without a context is answered with an unknown error", %{channel: channel} do
      assert {:error, %{status: 2, message: "Internal Server Error"}} =
               signal(channel, "event", nil)

      assert {:error, %{status: 2, message: "Internal Server Error"}} =
               list(channel, nil)
    end
  end

  describe "repeated signals" do
    test "keep the stored event and answer with the time of the call", %{channel: channel} do
      context = %Context{organization_id: "org", user_id: "user"}
      stored_at = ~U[2020-01-02 03:04:05Z]

      Repo.insert!(%Scouter.Storage.Event{
        organization_id: "org",
        project_id: "",
        user_id: "user",
        event_id: "event",
        inserted_at: stored_at,
        updated_at: stored_at
      })

      before = System.os_time(:second)
      assert {:ok, %{event: event}} = signal(channel, "event", context)

      assert event.id == "event"
      assert %Context{organization_id: "org", project_id: "", user_id: "user"} = event.context
      assert event.occured_at.seconds in before..System.os_time(:second)

      assert [%{inserted_at: ^stored_at, updated_at: ^stored_at}] =
               Repo.all(Scouter.Storage.Event)

      assert {:ok, %{events: [listed]}} = list(channel, context)
      assert listed.occured_at.seconds == DateTime.to_unix(stored_at)
      assert listed.occured_at.nanos == 0
    end
  end

  describe "listing" do
    setup %{channel: channel} do
      for context <- [
            %Context{organization_id: "org"},
            %Context{organization_id: "org", project_id: "project"},
            %Context{organization_id: "org", user_id: "user"},
            %Context{user_id: "user"}
          ],
          event_id <- ["one", "two"] do
        assert {:ok, _} = signal(channel, event_id, context)
      end

      :ok
    end

    test "a field left out of the context only matches events without it", %{channel: channel} do
      assert contexts(channel, %Context{organization_id: "org"}) == [{"org", "", ""}]
      assert contexts(channel, %Context{user_id: "user"}) == [{"", "", "user"}]

      assert contexts(channel, %Context{organization_id: "org", user_id: "user"}) ==
               [{"org", "", "user"}]

      assert contexts(channel, %Context{project_id: "project"}) == []
      assert contexts(channel, %Context{}) == []
    end

    test "event ids narrow the result, and no ids means all events", %{channel: channel} do
      context = %Context{organization_id: "org"}

      assert ids(channel, context, []) == ["one", "two"]
      assert ids(channel, context, ["two", "missing"]) == ["two"]
      assert ids(channel, context, ["missing"]) == []
    end
  end

  test "names keep their exact bytes", %{channel: channel} do
    context = %Context{organization_id: "Ž org", project_id: "проект", user_id: "日本 😀"}

    for event_id <- ["žluťoučký kůň", " spaces ", "quote's \"%_\\"] do
      assert {:ok, %{event: %{id: ^event_id}}} = signal(channel, event_id, context)
      assert {:ok, %{events: [event]}} = list(channel, context, [event_id])
      assert event.id == event_id
      assert event.context == context |> Context.encode() |> Context.decode()
    end
  end

  test "stored times are whole seconds in UTC", %{channel: channel} do
    before = System.os_time(:second)
    assert {:ok, %{event: event}} = signal(channel, "event", %Context{user_id: "user"})

    assert event.occured_at.nanos == 0
    assert event.occured_at.seconds in before..System.os_time(:second)

    assert %{rows: [[stored]]} = Repo.query!("SELECT inserted_at FROM events")
    assert stored == event.occured_at.seconds |> DateTime.from_unix!() |> DateTime.to_naive()
  end

  test "each call runs one query", %{channel: channel} do
    context = %Context{organization_id: "org"}

    assert [insert] = queries(fn -> {:ok, _} = signal(channel, "event", context) end)
    assert insert =~ ~r/^INSERT INTO "events" .* ON CONFLICT DO NOTHING$/

    assert [select] = queries(fn -> {:ok, _} = list(channel, context, ["event"]) end)
    assert select =~ ~r/^SELECT .* FROM "events"/
  end

  test "the health check reports a serving service", %{channel: channel} do
    assert {:ok, %HealthCheckResponse{status: :SERVING}} =
             Grpc.Health.V1.Health.Stub.check(channel, %HealthCheckRequest{})
  end

  test "each request logs its handler and its result", %{channel: channel} do
    log =
      capture_log(fn ->
        {:ok, _} = signal(channel, "event", %Context{user_id: "user"})
        {:ok, _} = list(channel, %Context{user_id: "user"})
      end)

    assert log =~ ~r/\[info\] Handled by Scouter\.GRPC\.Server\.signal\n/
    assert log =~ ~r/\[info\] Handled by Scouter\.GRPC\.Server\.list_events\n/
    assert length(Regex.scan(~r/\[info\] Response :ok in \d+(µs|ms)\n/u, log)) == 2
  end

  defp signal(channel, event_id, context) do
    Stub.signal(channel, %SignalRequest{event_id: event_id, context: context})
  end

  defp list(channel, context, event_ids \\ []) do
    Stub.list_events(channel, %ListEventsRequest{context: context, event_ids: event_ids})
  end

  defp contexts(channel, context) do
    {:ok, %{events: events}} = list(channel, context)

    events
    |> Enum.map(&{&1.context.organization_id, &1.context.project_id, &1.context.user_id})
    |> Enum.uniq()
  end

  defp ids(channel, context, event_ids) do
    {:ok, %{events: events}} = list(channel, context, event_ids)
    events |> Enum.map(& &1.id) |> Enum.sort()
  end

  defp queries(fun) do
    test = self()
    ref = make_ref()

    :telemetry.attach(
      ref,
      [:scouter, :repo, :query],
      fn _event, _measurements, metadata, _config -> send(test, {ref, metadata.query}) end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(ref)
    end

    collect(ref, [])
  end

  defp collect(ref, acc) do
    receive do
      {^ref, query} -> collect(ref, [query | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
