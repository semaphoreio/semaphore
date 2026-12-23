defmodule Audit.Streamer.ResendTest do
  @moduledoc "Events are marked as sent only after the storage has accepted the file."
  use ExUnit.Case

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Audit.Repo
  alias Audit.Streamer.Scheduler
  alias Ecto.Adapters.SQL.Sandbox
  alias InternalApi.Audit.StreamProvider
  alias Support.FakeS3

  @last_streamed ~U[2020-01-01 00:00:00Z]

  # A worker that is stopped loses its transaction, so this needs connections without the sandbox
  setup do
    :ok = Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
  end

  test "a file that is refused is sent again with the same name and the same bytes" do
    {:ok, answer} = Agent.start_link(fn -> {403, "<Error><Code>AccessDenied</Code></Error>"} end)
    server = FakeS3.start(fn _request -> Agent.get(answer, & &1) end)
    org_id = stream_to(server)

    log = capture_log(fn -> Scheduler.lock_and_process(org_id) end)
    assert log =~ "failed: http_error status=403 code=AccessDenied"
    assert unsent(org_id) == 3
    assert last_streamed(org_id) == @last_streamed

    Agent.update(answer, fn _ -> {200, ""} end)
    Scheduler.lock_and_process(org_id)
    assert unsent(org_id) == 0
    assert last_streamed(org_id) == ~U[2018-04-03 11:17:59Z]

    assert [refused, accepted] = FakeS3.requests(server)
    assert refused.path == accepted.path
    assert refused.body == accepted.body

    assert [failed, sent] = logs(org_id)
    assert failed.errors =~ "You might have not provided correct access key"
    assert failed.file_size == nil
    assert sent.errors == nil
    assert sent.file_size == String.length(accepted.body)
    assert failed.file_name == sent.file_name
    assert sent.file_name == "AuditLog-2018-04-03T11:17:39-2018-04-03T11:17:59.csv"
  end

  test "a worker that dies after the upload sends the same file again" do
    test = self()

    server =
      FakeS3.start(fn _request ->
        send(test, {:uploading, self()})

        receive do
          answer -> answer
        end
      end)

    org_id = stream_to(server)

    {worker, monitor} = spawn_monitor(fn -> Scheduler.lock_and_process(org_id) end)
    assert_receive {:uploading, storage}, 5_000
    Process.exit(worker, :kill)
    assert_receive {:DOWN, ^monitor, :process, ^worker, :killed}
    send(storage, {200, ""})

    assert unsent(org_id) == 3
    assert last_streamed(org_id) == @last_streamed
    assert logs(org_id) == []

    task = Task.async(fn -> process_when_unlocked(org_id) end)
    assert_receive {:uploading, storage}, 5_000
    send(storage, {200, ""})
    Task.await(task)

    assert unsent(org_id) == 0
    assert [first, second] = FakeS3.requests(server)
    assert {first.path, first.body} == {second.path, second.body}
  end

  test "events that are older than one file are sent with the next one" do
    server = FakeS3.start({200, ""})
    org_id = stream_to(server, Scheduler.max_events_limit() + 3)

    Scheduler.lock_and_process(org_id)
    assert unsent(org_id) == 3
    Scheduler.lock_and_process(org_id)
    assert unsent(org_id) == 0

    assert [first, second] = FakeS3.requests(server)
    assert lines(first.body) == Scheduler.max_events_limit() + 1
    assert lines(second.body) == 4

    # Nothing is left, so there is no third file
    Scheduler.lock_and_process(org_id)
    assert length(FakeS3.requests(server)) == 2
  end

  # The database keeps the lock until it notices that the first worker is gone
  defp process_when_unlocked(org_id) do
    case Scheduler.lock_and_process(org_id) do
      {:ok, {:error, nil}} -> Process.sleep(20) && process_when_unlocked(org_id)
      result -> result
    end
  end

  defp lines(body), do: body |> String.split("\r\n", trim: true) |> length()

  defp stream_to(server, events \\ 3) do
    org_id = Ecto.UUID.generate()

    {:ok, _} =
      Audit.Streamer.Config.create(%{
        org_id: org_id,
        provider: StreamProvider.value(:S3),
        metadata: FakeS3.metadata(server),
        cridentials: %{key_id: "FAKE-KEY-ID", key_secret: "fake-secret"},
        last_streamed: @last_streamed
      })

    rows =
      for i <- 1..events do
        %{
          resource: 6,
          operation: 0,
          medium: 0,
          org_id: org_id,
          user_id: Ecto.UUID.generate(),
          username: "user #{i}",
          operation_id: Ecto.UUID.generate(),
          ip_address: "192.0.2.1",
          resource_id: "id",
          resource_name: "name \"#{i}\", é",
          metadata: %{"i" => i},
          streamed: false,
          timestamp: DateTime.from_unix!(1_522_754_249 + 10 * min(i, 3))
        }
      end

    for part <- Enum.chunk_every(rows, 1000), do: Repo.insert_all(Audit.Event, part)

    on_exit(fn ->
      for table <- [Audit.Event, Audit.Streamer.Config, Audit.Streamer.Log],
          do: table |> where([row], row.org_id == ^org_id) |> Repo.delete_all()
    end)

    org_id
  end

  defp unsent(org_id), do: length(Audit.Event.all(%{org_id: org_id, streamed: false}))
  defp last_streamed(org_id), do: Audit.Streamer.Config.get_one!(%{org_id: org_id}).last_streamed

  defp logs(org_id) do
    Audit.Streamer.Log
    |> where([l], l.org_id == ^org_id)
    |> order_by([l], desc: is_nil(l.file_size))
    |> Repo.all()
  end
end
