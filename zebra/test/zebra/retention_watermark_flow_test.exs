defmodule Zebra.RetentionWatermarkFlowTest do
  use Zebra.DataCase

  import Ecto.Query

  alias Google.Protobuf.Timestamp
  alias InternalApi.Usage.OrganizationPolicyApply
  alias Zebra.LegacyRepo
  alias Zebra.Models.Job
  alias Zebra.Models.RetentionWatermark
  alias Zebra.Workers.JobDeletionPolicyMarker, as: Marker
  alias Zebra.Workers.JobDeletionPolicyWorker, as: Deleter

  @cutoff ~U[2026-01-01 00:00:00Z]

  setup do
    original_mode = Application.get_env(:zebra, :retention_mode)
    Application.put_env(:zebra, :retention_mode, "watermark")
    on_exit(fn -> Application.put_env(:zebra, :retention_mode, original_mode) end)
    :ok
  end

  test "a policy event deletes only unmarked jobs up to the cutoff, after the grace period" do
    org_id = Ecto.UUID.generate()

    old = for days <- [30, 20, 10], do: create_job(org_id, -days * 86_400)
    at_cutoff = create_job(org_id, 0)
    newer = create_job(org_id, 3600)
    marked = create_job(org_id, -40 * 86_400)
    other_org = create_job(Ecto.UUID.generate(), -40 * 86_400)

    in_one_hour = DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.truncate(:second)

    from(j in Job, where: j.id == ^marked.id)
    |> LegacyRepo.update_all(set: [expires_at: in_one_hour])

    Marker.handle_message(event(org_id))

    assert [@cutoff] ==
             from(w in RetentionWatermark,
               where: w.organization_id == ^org_id,
               select: w.cutoff_date
             )
             |> LegacyRepo.all()

    assert LegacyRepo.aggregate(from(j in Job, where: is_nil(j.expires_at)), :count) == 6

    assert run_deleter() == 0

    past = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
    LegacyRepo.update_all(RetentionWatermark, set: [effective_at: past])

    assert run_deleter() == 4
    assert Enum.all?(old ++ [at_cutoff], &(LegacyRepo.get(Job, &1.id) == nil))

    for kept <- [newer, marked, other_org] do
      assert LegacyRepo.get(Job, kept.id)
    end
  end

  defp run_deleter do
    before = LegacyRepo.aggregate(Job, :count)
    worker = %Deleter{limit: 2, naptime: 1, longnaptime: 1}

    _worker =
      Enum.reduce(1..4, worker, fn _, worker ->
        {_deleted_any?, worker} = Deleter.step(worker)
        worker
      end)

    before - LegacyRepo.aggregate(Job, :count)
  end

  defp create_job(org_id, seconds_from_cutoff) do
    created_at = DateTime.add(@cutoff, seconds_from_cutoff, :second)

    {:ok, job} =
      Support.Factories.Job.create(:finished, %{
        organization_id: org_id,
        created_at: created_at,
        updated_at: created_at
      })

    job
  end

  defp event(org_id) do
    %OrganizationPolicyApply{
      org_id: org_id,
      cutoff_date: Timestamp.new(seconds: DateTime.to_unix(@cutoff))
    }
    |> OrganizationPolicyApply.encode()
  end
end
