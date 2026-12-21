defmodule Zebra.Models.RetentionWatermarkTest do
  use Zebra.DataCase

  alias Zebra.Models.RetentionWatermark

  defp days_ago(days) do
    DateTime.utc_now() |> DateTime.add(-days * 86_400, :second) |> DateTime.truncate(:second)
  end

  defp make_effective(org_id) do
    import Ecto.Query

    from(w in RetentionWatermark, where: w.organization_id == ^org_id)
    |> Zebra.LegacyRepo.update_all(set: [effective_at: days_ago(1)])
  end

  defp cutoffs(org_id) do
    import Ecto.Query

    from(w in RetentionWatermark,
      where: w.organization_id == ^org_id,
      order_by: w.cutoff_date,
      select: w.cutoff_date
    )
    |> Zebra.LegacyRepo.all()
  end

  test "a recorded cutoff is not effective before the grace period ends" do
    org_id = Ecto.UUID.generate()

    :ok = RetentionWatermark.record(org_id, days_ago(40), 15)

    assert RetentionWatermark.effective_cutoff(org_id) == nil
    assert cutoffs(org_id) == [days_ago(40)] |> Enum.map(&DateTime.truncate(&1, :second))
  end

  test "the newest cutoff past its grace period is the effective one" do
    org_id = Ecto.UUID.generate()
    old_cutoff = days_ago(41)
    new_cutoff = days_ago(40)

    :ok = RetentionWatermark.record(org_id, old_cutoff, 15)
    make_effective(org_id)
    :ok = RetentionWatermark.record(org_id, new_cutoff, 15)

    assert RetentionWatermark.effective_cutoff(org_id) == old_cutoff
    assert {org_id, old_cutoff} in RetentionWatermark.effective()
  end

  test "recording the same cutoff again keeps its first effective time" do
    org_id = Ecto.UUID.generate()
    cutoff = days_ago(40)

    :ok = RetentionWatermark.record(org_id, cutoff, 15)
    make_effective(org_id)
    :ok = RetentionWatermark.record(org_id, cutoff, 15)

    assert RetentionWatermark.effective_cutoff(org_id) == cutoff
  end

  test "a cutoff that moves back drops the later cutoffs" do
    org_id = Ecto.UUID.generate()
    longer_retention_cutoff = days_ago(90)

    :ok = RetentionWatermark.record(org_id, days_ago(40), 15)
    make_effective(org_id)
    :ok = RetentionWatermark.record(org_id, longer_retention_cutoff, 15)

    assert RetentionWatermark.effective_cutoff(org_id) == nil
    assert cutoffs(org_id) == [longer_retention_cutoff]
  end

  test "cutoffs older than the effective one are pruned" do
    org_id = Ecto.UUID.generate()
    newer = days_ago(40)

    :ok = RetentionWatermark.record(org_id, days_ago(41), 15)
    :ok = RetentionWatermark.record(org_id, newer, 15)
    make_effective(org_id)
    :ok = RetentionWatermark.record(org_id, days_ago(39), 15)

    assert cutoffs(org_id) == [newer, days_ago(39)]
  end

  test "clear removes every cutoff of the organization" do
    org_id = Ecto.UUID.generate()
    other_org_id = Ecto.UUID.generate()

    :ok = RetentionWatermark.record(org_id, days_ago(40), 15)
    :ok = RetentionWatermark.record(other_org_id, days_ago(40), 15)
    :ok = RetentionWatermark.clear(org_id)

    assert cutoffs(org_id) == []
    assert length(cutoffs(other_org_id)) == 1
  end
end
