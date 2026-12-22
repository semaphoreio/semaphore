defmodule Zebra.Workers.JobDeletionPolicyMarkerTest do
  use Zebra.DataCase

  alias Google.Protobuf.Timestamp
  alias InternalApi.Usage.OrganizationPolicyApply
  import Mock

  alias Zebra.Models.Job
  alias Zebra.Models.RetentionMarkingCursor
  alias Zebra.Models.RetentionWatermark
  alias Zebra.Workers.JobDeletionPolicyMarker, as: Worker

  describe ".handle_message" do
    setup do
      original_config = Application.get_env(:zebra, Worker)

      on_exit(fn ->
        Application.put_env(:zebra, Worker, original_config)
      end)

      {:ok, original_config: original_config || []}
    end

    test "marks eligible jobs for deletion", %{original_config: original_config} do
      days = 3
      Application.put_env(:zebra, Worker, Keyword.put(original_config, :days, days))

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      older_created_at = DateTime.add(cutoff_date, -3600, :second)
      newer_created_at = DateTime.add(cutoff_date, 3600, :second)

      {:ok, job_to_mark} =
        Support.Factories.Job.create(:finished, %{
          organization_id: org_id,
          created_at: older_created_at,
          updated_at: older_created_at
        })

      {:ok, newer_job} =
        Support.Factories.Job.create(:finished, %{
          organization_id: org_id,
          created_at: newer_created_at,
          updated_at: newer_created_at
        })

      {:ok, other_org_job} =
        Support.Factories.Job.create(:finished, %{
          organization_id: Ecto.UUID.generate(),
          created_at: older_created_at,
          updated_at: older_created_at
        })

      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: org_id, cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      Worker.handle_message(message)

      {:ok, updated_job} = Job.find(job_to_mark.id)

      assert updated_job.expires_at
      assert DateTime.diff(updated_job.expires_at, DateTime.utc_now()) > 0

      assert {:ok, newer_job} = Job.find(newer_job.id)
      assert is_nil(newer_job.expires_at)

      assert {:ok, other_org_job} = Job.find(other_org_job.id)
      assert is_nil(other_org_job.expires_at)
    end

    test "raises when cutoff date is missing", %{original_config: original_config} do
      Application.put_env(:zebra, Worker, original_config)

      message =
        %OrganizationPolicyApply{org_id: Ecto.UUID.generate(), cutoff_date: nil}
        |> OrganizationPolicyApply.encode()

      assert_raise ArgumentError, "cutoff_date is missing in policy payload", fn ->
        Worker.handle_message(message)
      end
    end

    test "raises when org_id is empty string (proto3 default)", %{
      original_config: original_config
    } do
      Application.put_env(:zebra, Worker, Keyword.put(original_config, :days, 3))

      cutoff_date = DateTime.utc_now() |> DateTime.truncate(:second)
      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: "", cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      assert_raise ArgumentError, "org_id is missing in policy payload", fn ->
        Worker.handle_message(message)
      end
    end

    test "raises when org_id is not a valid UUID", %{original_config: original_config} do
      Application.put_env(:zebra, Worker, Keyword.put(original_config, :days, 3))

      cutoff_date = DateTime.utc_now() |> DateTime.truncate(:second)
      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: "invalid-uuid", cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      assert_raise ArgumentError, ~r/Invalid org_id format/, fn ->
        Worker.handle_message(message)
      end
    end

    test "uses default grace period (14 days) when configuration is missing" do
      Application.delete_env(:zebra, Worker)

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      older_created_at = DateTime.add(cutoff_date, -3600, :second)

      {:ok, job_to_mark} =
        Support.Factories.Job.create(:finished, %{
          organization_id: org_id,
          created_at: older_created_at,
          updated_at: older_created_at
        })

      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: org_id, cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      # Should not raise, should use default grace period (14 days)
      Worker.handle_message(message)

      {:ok, updated_job} = Job.find(job_to_mark.id)
      assert updated_job.expires_at
    end

    test "uses default grace period (14 days) when days value is missing", %{
      original_config: original_config
    } do
      Application.put_env(:zebra, Worker, Keyword.delete(original_config, :days))

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      older_created_at = DateTime.add(cutoff_date, -3600, :second)

      {:ok, job_to_mark} =
        Support.Factories.Job.create(:finished, %{
          organization_id: org_id,
          created_at: older_created_at,
          updated_at: older_created_at
        })

      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: org_id, cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      # Should not raise, should use default grace period (14 days)
      Worker.handle_message(message)

      {:ok, updated_job} = Job.find(job_to_mark.id)
      assert updated_job.expires_at
    end

    test "uses minimum grace period (7 days) when configured below minimum", %{
      original_config: original_config
    } do
      Application.put_env(:zebra, Worker, Keyword.put(original_config, :days, 5))

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      older_created_at = DateTime.add(cutoff_date, -3600, :second)

      {:ok, job_to_mark} =
        Support.Factories.Job.create(:finished, %{
          organization_id: org_id,
          created_at: older_created_at,
          updated_at: older_created_at
        })

      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: org_id, cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      # Should not raise, should use minimum grace period (7 days)
      Worker.handle_message(message)

      {:ok, updated_job} = Job.find(job_to_mark.id)
      assert updated_job.expires_at
    end

    test "uses default grace period (14 days) when days is invalid", %{
      original_config: original_config
    } do
      Application.put_env(:zebra, Worker, Keyword.put(original_config, :days, "invalid"))

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      older_created_at = DateTime.add(cutoff_date, -3600, :second)

      {:ok, job_to_mark} =
        Support.Factories.Job.create(:finished, %{
          organization_id: org_id,
          created_at: older_created_at,
          updated_at: older_created_at
        })

      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: org_id, cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      # Should not raise, should use default grace period (14 days)
      Worker.handle_message(message)

      {:ok, updated_job} = Job.find(job_to_mark.id)
      assert updated_job.expires_at
    end

    test "uses minimum grace period (7 days) when days is zero", %{
      original_config: original_config
    } do
      Application.put_env(:zebra, Worker, Keyword.put(original_config, :days, 0))

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      older_created_at = DateTime.add(cutoff_date, -3600, :second)

      {:ok, job_to_mark} =
        Support.Factories.Job.create(:finished, %{
          organization_id: org_id,
          created_at: older_created_at,
          updated_at: older_created_at
        })

      cutoff_timestamp = Timestamp.new(seconds: DateTime.to_unix(cutoff_date))

      message =
        %OrganizationPolicyApply{org_id: org_id, cutoff_date: cutoff_timestamp}
        |> OrganizationPolicyApply.encode()

      # Should not raise, should use default grace period (14 days) since 0 is invalid
      Worker.handle_message(message)

      {:ok, updated_job} = Job.find(job_to_mark.id)
      assert updated_job.expires_at
    end

    test "marks every eligible job when they span several batches", %{
      original_config: original_config
    } do
      Application.put_env(:zebra, Worker, Keyword.put(original_config, :batch_size, 2))

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      jobs =
        Enum.map([300, 200, 200, 200, 100], fn seconds ->
          created_at = DateTime.add(cutoff_date, -seconds, :second)

          {:ok, job} =
            Support.Factories.Job.create(:finished, %{
              organization_id: org_id,
              created_at: created_at,
              updated_at: created_at
            })

          job
        end)

      message =
        %OrganizationPolicyApply{
          org_id: org_id,
          cutoff_date: Timestamp.new(seconds: DateTime.to_unix(cutoff_date))
        }
        |> OrganizationPolicyApply.encode()

      Worker.handle_message(message)

      for job <- jobs do
        {:ok, updated_job} = Job.find(job.id)
        assert updated_job.expires_at
      end
    end
  end

  describe ".handle_message retention modes" do
    setup do
      original_config = Application.get_env(:zebra, Worker)
      original_mode = Application.get_env(:zebra, :retention_mode)

      on_exit(fn ->
        Application.put_env(:zebra, Worker, original_config)
        Application.put_env(:zebra, :retention_mode, original_mode)
      end)

      org_id = Ecto.UUID.generate()

      cutoff_date =
        DateTime.utc_now()
        |> DateTime.add(-3600, :second)
        |> DateTime.truncate(:second)

      create = fn seconds_before_cutoff ->
        created_at = DateTime.add(cutoff_date, -seconds_before_cutoff, :second)

        {:ok, job} =
          Support.Factories.Job.create(:finished, %{
            organization_id: org_id,
            created_at: created_at,
            updated_at: created_at
          })

        job
      end

      message = fn cutoff ->
        %OrganizationPolicyApply{
          org_id: org_id,
          cutoff_date: Timestamp.new(seconds: DateTime.to_unix(cutoff))
        }
        |> OrganizationPolicyApply.encode()
      end

      {:ok,
       original_config: original_config || [],
       org_id: org_id,
       cutoff_date: cutoff_date,
       create: create,
       message: message}
    end

    test "watermark mode records the cutoff and marks no job", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      job = ctx.create.(100)

      Worker.handle_message(ctx.message.(ctx.cutoff_date))

      assert Job.reload(job).expires_at == nil
      assert RetentionMarkingCursor.get(ctx.org_id) == nil

      assert [{ctx.cutoff_date, true}] ==
               watermarks(ctx.org_id)
               |> Enum.map(fn {cutoff_date, effective_at} ->
                 {cutoff_date, DateTime.diff(effective_at, DateTime.utc_now()) > 6 * 86_400}
               end)
    end

    test "watermark mode still unmarks jobs newer than the cutoff", ctx do
      Application.put_env(:zebra, :retention_mode, "watermark")
      job = ctx.create.(-100)
      {:ok, _} = Job.update(job, %{expires_at: ctx.cutoff_date})

      Worker.handle_message(ctx.message.(ctx.cutoff_date))

      assert Job.reload(job).expires_at == nil
    end

    test "mark mode clears the watermarks of the organization", ctx do
      :ok = RetentionWatermark.record(ctx.org_id, ctx.cutoff_date, 15)

      Worker.handle_message(ctx.message.(ctx.cutoff_date))

      assert watermarks(ctx.org_id) == []
    end

    test "mark mode saves the cursor and resumes after it", ctx do
      behind_cursor = ctx.create.(300)

      :ok =
        RetentionMarkingCursor.put(
          ctx.org_id,
          {DateTime.add(ctx.cutoff_date, -200), Ecto.UUID.generate()}
        )

      after_cursor = ctx.create.(100)

      Worker.handle_message(ctx.message.(ctx.cutoff_date))

      assert Job.reload(behind_cursor).expires_at == nil
      assert Job.reload(after_cursor).expires_at
      assert RetentionMarkingCursor.get(ctx.org_id) == {after_cursor.created_at, after_cursor.id}
    end

    test "mark mode drops a cursor that is past the cutoff", ctx do
      job = ctx.create.(100)

      :ok =
        RetentionMarkingCursor.put(
          ctx.org_id,
          {DateTime.add(ctx.cutoff_date, 200), Ecto.UUID.generate()}
        )

      Worker.handle_message(ctx.message.(ctx.cutoff_date))

      assert Job.reload(job).expires_at
      assert RetentionMarkingCursor.get(ctx.org_id) == {job.created_at, job.id}
    end

    test "mark mode stops at the time budget and republishes the event", ctx do
      config = Keyword.merge(ctx.original_config, batch_size: 1, time_budget_sec: 1)
      Application.put_env(:zebra, Worker, config)

      first = ctx.create.(300)
      second = ctx.create.(200)
      message = ctx.message.(ctx.cutoff_date)
      test_pid = self()

      with_mocks [
        {Job, [:passthrough],
         mark_jobs_for_deletion: fn org_id, cutoff_date, days, limit, cursor ->
           Process.sleep(1100)
           :meck.passthrough([org_id, cutoff_date, days, limit, cursor])
         end},
        {Tackle, [],
         publish: fn payload, opts ->
           send(test_pid, {:published, payload, opts})
           :ok
         end}
      ] do
        Worker.handle_message(message)
      end

      assert Job.reload(first).expires_at
      assert Job.reload(second).expires_at == nil
      assert RetentionMarkingCursor.get(ctx.org_id) == {first.created_at, first.id}

      assert_received {:published, ^message, opts}
      assert opts[:exchange] == "zebra.usage.apply_organization_policy"
      assert opts[:routing_key] == "usage.apply_organization_policy"

      Application.put_env(:zebra, Worker, Keyword.put(config, :time_budget_sec, 0))
      Worker.handle_message(message)

      assert Job.reload(second).expires_at
    end

    test "mark mode does not republish when it finishes inside the budget", ctx do
      job = ctx.create.(300)
      test_pid = self()

      with_mock Tackle, publish: fn _, _ -> send(test_pid, :published) end do
        Worker.handle_message(ctx.message.(ctx.cutoff_date))
      end

      assert Job.reload(job).expires_at
      refute_received :published
    end

    test "mark mode takes each batch from the stored cursor", ctx do
      config = Keyword.merge(ctx.original_config, batch_size: 1, time_budget_sec: 0)
      Application.put_env(:zebra, Worker, config)

      first = ctx.create.(300)
      taken_by_other_delivery = ctx.create.(200)
      third = ctx.create.(100)

      other_cursor = {taken_by_other_delivery.created_at, taken_by_other_delivery.id}

      with_mock RetentionMarkingCursor, [:passthrough],
        put: fn org_id, cursor ->
          cursor = if cursor == {first.created_at, first.id}, do: other_cursor, else: cursor
          :meck.passthrough([org_id, cursor])
        end do
        Worker.handle_message(ctx.message.(ctx.cutoff_date))
      end

      assert Job.reload(first).expires_at
      assert Job.reload(taken_by_other_delivery).expires_at == nil
      assert Job.reload(third).expires_at
    end
  end

  defp watermarks(org_id) do
    import Ecto.Query

    from(w in RetentionWatermark,
      where: w.organization_id == ^org_id,
      select: {w.cutoff_date, w.effective_at}
    )
    |> Zebra.LegacyRepo.all()
  end
end
