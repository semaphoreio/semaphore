defmodule Zebra.Workers.JobDeletionPolicyWorkerTest do
  use Zebra.DataCase

  alias Zebra.Models.Job
  alias Zebra.Models.RetentionDeletionCursor
  alias Zebra.Models.RetentionWatermark
  alias Zebra.Workers.JobDeletionPolicyWorker, as: Worker

  describe "tick/1" do
    test "returns false when no expired jobs found" do
      worker = %Worker{limit: 10, naptime: 1000, longnaptime: 5000}

      with_mock Job, claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end do
        result = Worker.tick(worker)

        assert result == false
        assert_called(Job.claim_and_delete_expired_jobs(10))
      end
    end

    test "returns true when jobs are deleted successfully" do
      worker = %Worker{limit: 10, naptime: 1000, longnaptime: 5000}

      with_mocks [
        {Job, [], [claim_and_delete_expired_jobs: fn _limit -> {:ok, 2, 2} end]},
        {Watchman, [], [submit: fn _metric, _value, _type -> :ok end]}
      ] do
        result = Worker.tick(worker)

        assert result == true
        assert_called(Job.claim_and_delete_expired_jobs(10))
        assert_called(Watchman.submit({"retention.deleted", []}, 2, :count))
      end
    end

    test "returns false when error occurs during deletion" do
      worker = %Worker{limit: 10, naptime: 1000, longnaptime: 5000}

      with_mock Job, claim_and_delete_expired_jobs: fn _limit -> {:error, "database error"} end do
        result = Worker.tick(worker)

        assert result == false
        assert_called(Job.claim_and_delete_expired_jobs(10))
      end
    end

    test "returns false when publish_job_deletion_events fails" do
      worker = %Worker{limit: 10, naptime: 1000, longnaptime: 5000}

      with_mock Job,
        claim_and_delete_expired_jobs: fn _limit -> {:error, {:error, "amqp error"}} end do
        result = Worker.tick(worker)

        assert result == false
        assert_called(Job.claim_and_delete_expired_jobs(10))
      end
    end

    test "handles partial deletions (stop requests vs jobs count differs)" do
      worker = %Worker{limit: 10, naptime: 1000, longnaptime: 5000}

      with_mocks [
        {Job, [], [claim_and_delete_expired_jobs: fn _limit -> {:ok, 1, 2} end]},
        {Watchman, [], [submit: fn _metric, _value, _type -> :ok end]}
      ] do
        result = Worker.tick(worker)

        assert result == true
        assert_called(Job.claim_and_delete_expired_jobs(10))
        # Watchman should report the number of deleted jobs
        assert_called(Watchman.submit({"retention.deleted", []}, 2, :count))
      end
    end
  end

  describe "step/1" do
    setup do
      original_mode = Application.get_env(:zebra, :retention_mode)
      on_exit(fn -> Application.put_env(:zebra, :retention_mode, original_mode) end)

      org_id = Ecto.UUID.generate()
      cutoff_date = ~U[2026-01-01 00:00:00Z]
      worker = %Worker{limit: 10, naptime: 1000, longnaptime: 5000}

      {:ok, org_id: org_id, cutoff_date: cutoff_date, worker: worker}
    end

    defp expire_cursor(org_id) do
      set_at = DateTime.utc_now() |> DateTime.add(-7200, :second) |> DateTime.truncate(:second)

      from(c in RetentionDeletionCursor, where: c.organization_id == ^org_id)
      |> Zebra.LegacyRepo.update_all(set: [set_at: set_at])
    end

    test "mark mode never deletes by watermark", ctx do
      Application.put_env(:zebra, :retention_mode, "mark")

      with_mocks [
        {Job, [], [claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]}
      ] do
        assert {false, _worker} = Worker.step(ctx.worker)
        assert_not_called(RetentionWatermark.effective())
      end
    end

    test "watermark mode deletes jobs older than each effective cutoff and stores the cursor",
         ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      cursor = {ctx.cutoff_date, Ecto.UUID.generate()}

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn _org_id, _cutoff, _limit, _cursor ->
             {:ok, 0, 3, cursor}
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]},
        {Watchman, [], [submit: fn _metric, _value, _type -> :ok end]}
      ] do
        assert {true, _worker} = Worker.step(ctx.worker)
        assert_called(Job.claim_and_delete_jobs_before(ctx.org_id, ctx.cutoff_date, 10, nil))
        assert_called(Watchman.submit({"retention.deleted", []}, 3, :count))
        assert {^cursor, _set_at} = RetentionDeletionCursor.get(ctx.org_id)
      end
    end

    test "watermark mode: a restarted worker continues from the stored cursor", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      cursor = {ctx.cutoff_date, Ecto.UUID.generate()}
      RetentionDeletionCursor.advance(ctx.org_id, cursor)

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn _org_id, _cutoff, _limit, cursor ->
             {:ok, 0, 0, cursor}
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]}
      ] do
        assert {false, _worker} = Worker.step(%Worker{limit: 10, naptime: 1000})
        assert_called(Job.claim_and_delete_jobs_before(ctx.org_id, ctx.cutoff_date, 10, cursor))
      end
    end

    test "watermark mode: a query timeout does not raise and keeps the cursor", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      cursor = {ctx.cutoff_date, Ecto.UUID.generate()}
      RetentionDeletionCursor.advance(ctx.org_id, cursor)

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn _org_id, _cutoff, _limit, _cursor ->
             raise DBConnection.ConnectionError, "tcp recv: closed (the connection was closed)"
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]}
      ] do
        assert {false, _worker} = Worker.step(ctx.worker)
        assert {^cursor, _set_at} = RetentionDeletionCursor.get(ctx.org_id)
      end
    end

    test "a query timeout on expired jobs does not raise", ctx do
      with_mock Job,
        claim_and_delete_expired_jobs: fn _limit ->
          raise DBConnection.ConnectionError, "tcp recv: closed"
        end do
        assert Worker.tick(ctx.worker) == false
      end
    end

    test "watermark mode: an expired cursor is swept from the start and renewed", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      cursor = {ctx.cutoff_date, Ecto.UUID.generate()}
      RetentionDeletionCursor.advance(ctx.org_id, cursor)
      expire_cursor(ctx.org_id)

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn _org_id, _cutoff, _limit, cursor ->
             {:ok, 0, 0, cursor}
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]}
      ] do
        assert {false, _worker} = Worker.step(ctx.worker)
        assert_called(Job.claim_and_delete_jobs_before(ctx.org_id, ctx.cutoff_date, 10, nil))
        assert {^cursor, set_at} = RetentionDeletionCursor.get(ctx.org_id)
        assert DateTime.diff(DateTime.utc_now(), set_at) < 60
      end
    end

    test "watermark mode: the sweep goes on while it deletes full batches behind the cursor",
         ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      cursor = {ctx.cutoff_date, Ecto.UUID.generate()}
      behind = {DateTime.add(ctx.cutoff_date, -86_400, :second), Ecto.UUID.generate()}
      RetentionDeletionCursor.advance(ctx.org_id, cursor)
      expire_cursor(ctx.org_id)

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn _org_id, _cutoff, _limit, _cursor ->
             {:ok, 0, 10, behind}
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]},
        {Watchman, [], [submit: fn _metric, _value, _type -> :ok end]}
      ] do
        assert {true, _worker} = Worker.step(ctx.worker)
        assert {^cursor, set_at} = RetentionDeletionCursor.get(ctx.org_id)
        assert DateTime.diff(DateTime.utc_now(), set_at) > 3600
      end
    end

    test "watermark mode: a failed sweep falls back to the stored cursor", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      cursor = {ctx.cutoff_date, Ecto.UUID.generate()}
      RetentionDeletionCursor.advance(ctx.org_id, cursor)
      expire_cursor(ctx.org_id)

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn
             _org_id, _cutoff, _limit, nil -> raise DBConnection.ConnectionError, "timeout"
             _org_id, _cutoff, _limit, cursor -> {:ok, 0, 0, cursor}
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]}
      ] do
        assert {false, _worker} = Worker.step(ctx.worker)
        assert {false, _worker} = Worker.step(ctx.worker)
        assert_called(Job.claim_and_delete_jobs_before(ctx.org_id, ctx.cutoff_date, 10, cursor))
      end
    end

    test "watermark mode reports nothing deleted when no job is old enough", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn _org_id, _cutoff, _limit, cursor ->
             {:ok, 0, 0, cursor}
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]}
      ] do
        assert {false, _worker} = Worker.step(ctx.worker)
      end
    end

    test "watermark mode survives a failed claim", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")

      with_mocks [
        {Job, [],
         [
           claim_and_delete_expired_jobs: fn _limit -> {:ok, 0, 0} end,
           claim_and_delete_jobs_before: fn _org_id, _cutoff, _limit, _cursor ->
             {:error, "database error"}
           end
         ]},
        {RetentionWatermark, [], [effective: fn -> [{ctx.org_id, ctx.cutoff_date}] end]}
      ] do
        assert {false, _worker} = Worker.step(ctx.worker)
      end
    end
  end
end
