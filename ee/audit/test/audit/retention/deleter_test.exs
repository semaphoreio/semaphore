defmodule Audit.Retention.DeleterTest do
  use Support.DataCase

  import Ecto.Query
  import ExUnit.CaptureLog

  alias Audit.Event
  alias Audit.FeatureProviderInvalidatorWorker
  alias Audit.Retention
  alias Audit.Retention.Deleter
  alias Audit.Retention.Deletion
  alias Audit.Retention.PolicyMarker
  alias InternalApi.Feature.OrganizationFeaturesChanged
  alias Support.RetentionFixtures

  test "deletes only expired events for org that received retention policy event" do
    # The org must have the retention feature enabled for the policy to be applied.
    stub_retention_feature(true)

    # Older than the 400-day retention floor so the policy cutoff is accepted.
    cutoff =
      DateTime.add(DateTime.utc_now(), -401 * 86_400, :second) |> DateTime.truncate(:second)

    org_with_policy = Ecto.UUID.generate()
    org_without_policy = Ecto.UUID.generate()

    old_event_with_policy =
      RetentionFixtures.insert_event(%{
        org_id: org_with_policy,
        timestamp: DateTime.add(cutoff, -30 * 86_400, :second)
      })

    new_event_with_policy =
      RetentionFixtures.insert_event(%{
        org_id: org_with_policy,
        timestamp: DateTime.add(cutoff, 30 * 86_400, :second)
      })

    old_event_without_policy =
      RetentionFixtures.insert_event(%{
        org_id: org_without_policy,
        timestamp: DateTime.add(cutoff, -30 * 86_400, :second)
      })

    new_event_without_policy =
      RetentionFixtures.insert_event(%{
        org_id: org_without_policy,
        timestamp: DateTime.add(cutoff, 30 * 86_400, :second)
      })

    PolicyMarker.handle_message(RetentionFixtures.encode_policy_event(org_with_policy, cutoff))

    assert_marked(old_event_with_policy.id)
    assert_unmarked(new_event_with_policy.id)
    assert_unmarked(old_event_without_policy.id)
    assert_unmarked(new_event_without_policy.id)

    force_expiration(old_event_with_policy.id)

    tick()

    refute event_exists?(old_event_with_policy.id)
    assert event_exists?(new_event_with_policy.id)
    assert event_exists?(old_event_without_policy.id)
    assert event_exists?(new_event_without_policy.id)
  end

  test "keeps and unmarks already marked events once the feature is turned off" do
    stub_retention_feature(false)

    marked_event = insert_expired_event(500)

    tick()

    assert event_exists?(marked_event.id)
    assert_unmarked(marked_event.id)
  end

  test "keeps and unmarks expired events when the feature lookup fails" do
    stub_failing_feature_service()

    marked_event = insert_expired_event(500)

    tick()

    assert event_exists?(marked_event.id)
    assert_unmarked(marked_event.id)
  end

  test "stops deleting once the organization's feature change event arrives" do
    marked_event = insert_expired_event(500)
    org_id = marked_event.org_id

    stub_retention_feature(true)
    assert Retention.enabled?(org_id)

    stub_retention_feature(false)
    organization_features_changed(org_id)

    tick()

    assert event_exists?(marked_event.id)
    assert_unmarked(marked_event.id)
  end

  test "keeps expired events younger than a raised retention floor" do
    stub_retention_feature(true)
    put_min_retention_days(800)

    # Both were marked under the 400-day floor.
    within_floor = insert_expired_event(500)
    beyond_floor = insert_expired_event(900)

    tick()

    assert event_exists?(within_floor.id)
    assert_unmarked(within_floor.id)
    refute event_exists?(beyond_floor.id)
  end

  test "drains quickly after a full batch and backs off once caught up" do
    stub_retention_feature(true)

    # handle_info schedules :tick to the caller; here that is the test process,
    # so we can observe which cadence it picks via the timer.
    insert_expired_event(500)
    insert_expired_event(500)

    # batch_size 1 with 2 expired rows -> first tick deletes a full batch ->
    # short drain interval -> :tick arrives well within the window.
    drain_state = %{
      batch_size: 1,
      idle_interval_ms: 60_000,
      drain_interval_ms: 20,
      backlog_tick: 0,
      run_id: nil
    }

    {:noreply, _} = Deleter.handle_info(:tick, drain_state)
    assert_receive :tick, 2_000

    # One expired row left, batch_size 5 -> partial batch -> long idle interval ->
    # no :tick within the window.
    idle_state = %{
      batch_size: 5,
      idle_interval_ms: 60_000,
      drain_interval_ms: 20,
      backlog_tick: 0,
      run_id: nil
    }

    {:noreply, _} = Deleter.handle_info(:tick, idle_state)
    refute_receive :tick, 300
  end

  describe "deletion record" do
    test "the ticks of one run add up to one row per organization" do
      stub_retention_feature(true)
      org_id = Ecto.UUID.generate()
      [oldest, _, newest] = for days <- [600, 500, 450], do: insert_expired_event(days, org_id)

      state = %{
        batch_size: 2,
        idle_interval_ms: 60_000,
        drain_interval_ms: 60_000,
        backlog_tick: 0,
        run_id: nil
      }

      # A full batch keeps the run going; the partial one after it ends the run.
      {:noreply, %{run_id: run_id} = state} = Deleter.handle_info(:tick, state)
      assert run_id
      {:noreply, %{run_id: nil}} = Deleter.handle_info(:tick, state)

      assert [record] = deletions(org_id)
      assert record.run_id == run_id
      assert record.deleted == 3
      assert record.oldest_event_at == oldest.timestamp
      assert record.newest_event_at == newest.timestamp
    end

    test "a batch with two organizations gives one row for each" do
      stub_retention_feature(true)
      org_a = Ecto.UUID.generate()
      org_b = Ecto.UUID.generate()
      insert_expired_event(500, org_a)
      insert_expired_event(510, org_a)
      insert_expired_event(520, org_b)

      tick()

      assert [%{deleted: 2}] = deletions(org_a)
      assert [%{deleted: 1}] = deletions(org_b)
    end

    test "reports the deleted events when the unmark after the delete fails" do
      stub_retention_feature(true)
      insert_expired_event(500)
      # Younger than the floor, so it is unmarked, and the constraint fails that.
      insert_expired_event(100)

      Repo.query!(
        "ALTER TABLE events ADD CONSTRAINT keeps_expires_at CHECK (expires_at IS NOT NULL) NOT VALID"
      )

      log = capture_log(fn -> tick() end)

      assert log =~ "deleted=1"
      assert log =~ "delete error"
    end
  end

  describe "streams" do
    test "keeps events not exported yet while the organization has a stream, paused or not" do
      stub_retention_feature(true)

      active = insert_expired_event(500)
      RetentionFixtures.insert_stream(active.org_id, :ACTIVE)
      paused = insert_expired_event(500)
      RetentionFixtures.insert_stream(paused.org_id, :PAUSED)
      unknown = insert_expired_event(500)
      RetentionFixtures.insert_stream(unknown.org_id, :ACTIVE)
      set_streamed(unknown.id, nil)

      tick()

      for event <- [active, paused, unknown] do
        assert event_exists?(event.id)
        assert_unmarked(event.id)
      end
    end

    test "deletes kept events once they are exported or the stream is removed" do
      stub_retention_feature(true)

      exported_later = insert_expired_event(500)
      RetentionFixtures.insert_stream(exported_later.org_id, :ACTIVE)
      stream_removed = insert_expired_event(500)
      RetentionFixtures.insert_stream(stream_removed.org_id, :PAUSED)

      tick()
      assert event_exists?(exported_later.id)
      assert event_exists?(stream_removed.id)

      set_streamed(exported_later.id, true)
      force_expiration(exported_later.id)

      from(c in Audit.Streamer.Config, where: c.org_id == ^stream_removed.org_id)
      |> Repo.delete_all()

      force_expiration(stream_removed.id)

      tick()
      refute event_exists?(exported_later.id)
      refute event_exists?(stream_removed.id)
    end
  end

  defp tick do
    {:noreply, _state} =
      Deleter.handle_info(:tick, %{
        batch_size: 100,
        idle_interval_ms: 60_000,
        drain_interval_ms: 1_000,
        backlog_tick: 0,
        run_id: nil
      })
  end

  # An event `age_days` old whose grace period ended a minute ago.
  defp insert_expired_event(age_days, org_id \\ Ecto.UUID.generate()) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    RetentionFixtures.insert_event(%{
      org_id: org_id,
      timestamp: DateTime.add(now, -age_days * 86_400, :second),
      expires_at: DateTime.add(now, -60, :second)
    })
  end

  defp deletions(org_id), do: Repo.all(from(d in Deletion, where: d.org_id == ^org_id))

  defp set_streamed(event_id, streamed) do
    from(e in Event, where: e.id == ^event_id)
    |> Repo.update_all(set: [streamed: streamed])
  end

  defp organization_features_changed(org_id) do
    [org_id: org_id]
    |> OrganizationFeaturesChanged.new()
    |> OrganizationFeaturesChanged.encode()
    |> FeatureProviderInvalidatorWorker.organization_features_changed()
  end

  defp put_min_retention_days(days) do
    original_config = Application.get_env(:audit, Retention, [])
    config = Keyword.put(original_config, :min_retention_days, days)
    Application.put_env(:audit, Retention, config)
    on_exit(fn -> Application.put_env(:audit, Retention, original_config) end)
  end

  defp assert_marked(event_id) do
    refute is_nil(get_event(event_id).expires_at)
  end

  defp assert_unmarked(event_id) do
    assert is_nil(get_event(event_id).expires_at)
  end

  defp force_expiration(event_id) do
    expired_at =
      DateTime.utc_now()
      |> DateTime.add(-5, :second)
      |> DateTime.truncate(:second)

    from(e in Event, where: e.id == ^event_id)
    |> Repo.update_all(set: [expires_at: expired_at])
  end

  defp event_exists?(event_id), do: Repo.get(Event, event_id) != nil
  defp get_event(event_id), do: RetentionFixtures.get_event(event_id)
end
