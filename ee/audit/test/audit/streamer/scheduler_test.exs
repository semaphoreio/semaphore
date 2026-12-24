defmodule Audit.Streamer.SchedulerTest do
  use Support.DataCase

  import ExUnit.CaptureLog

  alias InternalApi.Audit.Event.{Resource, Operation, Medium}
  alias InternalApi, as: IA
  alias ExAws.S3
  alias Support.RetentionFixtures

  test "test locking and processing" do
    config = create_streamer_conf()
    evs = create_events(config.org_id)

    Audit.Streamer.Scheduler.lock_and_process(config.org_id)

    first = %{timestamp: DateTime.from_unix!(0)}
    last = %{timestamp: DateTime.from_unix!(40)}
    ## S3 get object to verify content
    object =
      S3.get_object(
        config.metadata.bucket_name,
        Audit.Streamer.Scheduler.new_file_name(first, last)
      )
      |> ExAws.request!(
        access_key_id: config.cridentials.key_id,
        secret_access_key: config.cridentials.key_secret,
        host: System.fetch_env!("S3_HOST"),
        port: 9090,
        scheme: "http://"
      )

    assert object.body == Audit.Streamer.FileFormatter.csv(evs)
  end

  test "test locking and batch processing" do
    config = create_streamer_conf()

    num_create = div(3 * Audit.Streamer.Scheduler.max_events_limit(), 2)
    _evs = create_events(config.org_id, num_create)

    events_before = Audit.Event.all(%{org_id: config.org_id})
    assert num_create == length(events_before)

    Audit.Streamer.Scheduler.lock_and_process(config.org_id)

    should_be_unprocessed = num_create - Audit.Streamer.Scheduler.max_events_limit()
    events_after_the_1st_processing = Audit.Event.all(%{org_id: config.org_id, streamed: false})
    assert should_be_unprocessed == length(events_after_the_1st_processing)

    Audit.Streamer.Scheduler.lock_and_process(config.org_id)
    events_after_the_2nd_processing = Audit.Event.all(%{org_id: config.org_id, streamed: false})
    assert Enum.empty?(events_after_the_2nd_processing)
  end

  test "a failing stream logs identifiers and an error summary, never credentials" do
    org_id = Ecto.UUID.generate()
    key_id = "FAKE-KEY-ID-0000"
    key_secret = "fake-key-secret-not-real"

    {:ok, _} =
      Audit.Streamer.Config.create(%{
        org_id: org_id,
        provider: IA.Audit.StreamProvider.value(:S3),
        metadata: %{
          bucket_name: "test-bucket",
          host: System.fetch_env!("S3_HOST"),
          port: 9090,
          scheme: "http://"
        },
        cridentials: %{key_id: key_id, key_secret: key_secret},
        last_streamed: Timex.shift(Timex.now(), days: -1)
      })

    create_events(org_id)
    config = Audit.Streamer.Config.get_one!(%{org_id: org_id})

    log =
      capture_log(fn ->
        assert {:error, _} = Audit.Streamer.Scheduler.process(config)
      end)

    assert log =~ "org_id=#{org_id}"
    assert log =~ "provider=S3"
    assert log =~ "status=ACTIVE"
    assert log =~ "http_error status=403"
    refute log =~ key_id
    refute log =~ key_secret
    refute log =~ "headers"
  end

  describe "oldest unexported event" do
    test "its age is reported for streams that never export, paused or not, and 0 once exported" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      paused_org = Ecto.UUID.generate()
      RetentionFixtures.insert_stream(paused_org, :PAUSED)

      RetentionFixtures.insert_event(%{
        org_id: paused_org,
        timestamp: DateTime.add(now, -3 * 86_400, :second)
      })

      exported_org = Ecto.UUID.generate()
      RetentionFixtures.insert_stream(exported_org, :ACTIVE)

      RetentionFixtures.insert_event(%{
        org_id: exported_org,
        timestamp: DateTime.add(now, -86_400, :second),
        streamed: true
      })

      no_stream_org = Ecto.UUID.generate()

      RetentionFixtures.insert_event(%{
        org_id: no_stream_org,
        timestamp: DateTime.add(now, -86_400, :second)
      })

      ages = Map.new(Audit.Streamer.Scheduler.oldest_unexported_ages(now))
      assert ages[paused_org] == 3 * 86_400
      assert ages[exported_org] == 0
      refute Map.has_key?(ages, no_stream_org)

      # Nothing gets exported, so the age keeps growing.
      later = DateTime.add(now, 86_400, :second)

      assert Map.new(Audit.Streamer.Scheduler.oldest_unexported_ages(later))[paused_org] ==
               4 * 86_400
    end

    test "every tick sends it, also when an export raises" do
      {:ok, _socket} = :gen_udp.open(8125, [:binary, active: true])
      stub_streaming_feature()
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      paused_org = Ecto.UUID.generate()
      RetentionFixtures.insert_stream(paused_org, :PAUSED)

      # Due for an export, with credentials that cannot be read.
      broken_org = Ecto.UUID.generate()

      broken_org
      |> RetentionFixtures.insert_stream()
      |> Ecto.Changeset.change(
        encrypted_credentials: "unreadable",
        last_streamed: DateTime.add(now, -2 * 86_400, :second)
      )
      |> Audit.Repo.update!()

      for org_id <- [paused_org, broken_org] do
        RetentionFixtures.insert_event(%{
          org_id: org_id,
          timestamp: DateTime.add(now, -86_400, :second)
        })
      end

      assert_raise MatchError, fn -> Audit.Streamer.Scheduler.tick() end

      packets = received_packets()

      for org_id <- [paused_org, broken_org] do
        assert Enum.any?(packets, &(&1 =~ ~r/#{org_id}.*oldest_unexported_age:\d+\|g$/))
      end
    end
  end

  defp received_packets(packets \\ []) do
    receive do
      {:udp, _socket, _address, _port, packet} -> received_packets([packet | packets])
    after
      500 -> packets
    end
  end

  defp stub_streaming_feature do
    response =
      IA.Feature.ListOrganizationFeaturesResponse.new(
        organization_features: [
          IA.Feature.OrganizationFeature.new(
            feature: IA.Feature.Feature.new(type: "audit_streaming"),
            availability:
              IA.Feature.Availability.new(
                state: IA.Feature.Availability.State.value(:ENABLED),
                quantity: 1
              )
          )
        ]
      )

    GrpcMock.stub(FeatureMock, :list_organization_features, response)
  end

  def create_streamer_conf do
    org_id = Ecto.UUID.generate()

    Audit.Streamer.Config.create(
      config = %{
        org_id: org_id,
        provider: IA.Audit.StreamProvider.value(:S3),
        metadata: %{
          bucket_name: "test-bucket",
          host: System.fetch_env!("S3_HOST"),
          port: 9090,
          scheme: "http://"
        },
        cridentials: %{
          key_id: "audit-key",
          key_secret: "the-cake-is-a-lie-secret"
        },
        paused: false,
        last_streamed: Timex.shift(Timex.now(), days: -1)
      }
    )

    config
  end

  def create_events(org_id) do
    operation1 = Ecto.UUID.generate()
    operation2 = Ecto.UUID.generate()
    _operation3 = Ecto.UUID.generate()

    user_id1 = Ecto.UUID.generate()
    user_id2 = Ecto.UUID.generate()
    events = []

    {:ok, _} =
      Audit.Event.create(
        ev = %{
          resource: Resource.value(:Secret),
          operation: Operation.value(:Added),
          org_id: org_id,
          user_id: user_id1,
          username: "hello",
          operation_id: operation1,
          ip_address: "1.1.1.1",
          timestamp: DateTime.from_unix!(0),
          resource_id: Ecto.UUID.generate(),
          resource_name: "my-secret",
          metadata: %{"hello" => "world"},
          medium: Medium.value(:Web)
        }
      )

    events = [ev | events]

    {:ok, _} =
      Audit.Event.create(
        ev = %{
          resource: Resource.value(:Secret),
          operation: Operation.value(:Added),
          org_id: org_id,
          user_id: user_id1,
          username: "hello",
          operation_id: operation1,
          ip_address: "1.1.1.1",
          timestamp: DateTime.from_unix!(20),
          resource_id: Ecto.UUID.generate(),
          resource_name: "my-secret",
          metadata: %{"hello" => "world", "how" => "are you?"},
          medium: Medium.value(:Web)
        }
      )

    events = [ev | events]

    {:ok, _} =
      Audit.Event.create(
        ev = %{
          resource: Resource.value(:Secret),
          operation: Operation.value(:Removed),
          org_id: org_id,
          user_id: user_id2,
          username: "hello",
          operation_id: operation2,
          ip_address: "1.2.1.1",
          timestamp: DateTime.from_unix!(30),
          resource_id: Ecto.UUID.generate(),
          resource_name: "my-secret",
          metadata: %{"hello" => "world"},
          medium: Medium.value(:Web)
        }
      )

    events = [ev | events]

    {:ok, _} =
      Audit.Event.create(
        ev = %{
          resource: Resource.value(:Secret),
          operation: Operation.value(:Removed),
          org_id: org_id,
          user_id: user_id2,
          username: "hello",
          operation_id: operation2,
          ip_address: "1.2.1.1",
          timestamp: DateTime.from_unix!(40),
          resource_id: Ecto.UUID.generate(),
          resource_name: "my-secret",
          metadata: %{"hello" => "world", "how" => "are you doing?"},
          medium: Medium.value(:Web)
        }
      )

    events = [ev | events]

    Enum.reverse(events)
  end

  def create_events(org_id, qty) do
    1..qty
    |> Enum.each(&create_event(org_id, &1))
  end

  defp create_event(org_id, id) do
    {:ok, _} =
      Audit.Event.create(
        _ev = %{
          resource: Resource.value(:Secret),
          operation: Operation.value(:Added),
          org_id: org_id,
          user_id: Ecto.UUID.generate(),
          username: "hello #{id}",
          operation_id: Ecto.UUID.generate(),
          ip_address: "1.1.1.1",
          timestamp: DateTime.from_unix!(0),
          resource_id: Ecto.UUID.generate(),
          resource_name: "my-secret",
          metadata: %{"hello #{id}" => "world #{id}"},
          medium: Medium.value(:Web)
        }
      )
  end
end
