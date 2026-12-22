defmodule Ppl.Retention.WatermarksTest do
  use ExUnit.Case

  import Ecto.Query

  alias Ppl.EctoRepo
  alias Ppl.Retention.Watermarks

  setup do
    Test.Helpers.truncate_db()
    EctoRepo.delete_all(Watermarks)
    :ok
  end

  test "a recorded cutoff is not effective before the grace period ends" do
    org_id = UUID.uuid4()

    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00.000000], 15)

    assert Watermarks.effective_cutoff(org_id) == nil
    assert cutoffs(org_id) == [~N[2025-06-01 12:00:00.000000]]
  end

  test "a cutoff with second precision is recorded" do
    org_id = UUID.uuid4()

    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00], 15)

    assert cutoffs(org_id) == [~N[2025-06-01 12:00:00.000000]]
  end

  test "the newest cutoff past its grace period is the effective one" do
    org_id = UUID.uuid4()

    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00.000000], 15)
    make_effective(org_id)
    :ok = Watermarks.record(org_id, ~N[2025-06-02 12:00:00.000000], 15)

    assert Watermarks.effective_cutoff(org_id) == ~N[2025-06-01 12:00:00.000000]
    assert {org_id, ~N[2025-06-01 12:00:00.000000]} in Watermarks.effective()
  end

  test "recording the same cutoff again keeps its first effective time" do
    org_id = UUID.uuid4()

    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00.000000], 15)
    make_effective(org_id)
    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00.000000], 15)

    assert Watermarks.effective_cutoff(org_id) == ~N[2025-06-01 12:00:00.000000]
  end

  test "a cutoff that moves back drops the later cutoffs" do
    org_id = UUID.uuid4()

    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00.000000], 15)
    make_effective(org_id)
    :ok = Watermarks.record(org_id, ~N[2025-04-01 12:00:00.000000], 15)

    assert Watermarks.effective_cutoff(org_id) == nil
    assert cutoffs(org_id) == [~N[2025-04-01 12:00:00.000000]]
  end

  test "cutoffs older than the effective one are pruned" do
    org_id = UUID.uuid4()

    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00.000000], 15)
    :ok = Watermarks.record(org_id, ~N[2025-06-02 12:00:00.000000], 15)
    make_effective(org_id)
    :ok = Watermarks.record(org_id, ~N[2025-06-03 12:00:00.000000], 15)

    assert cutoffs(org_id) == [~N[2025-06-02 12:00:00.000000], ~N[2025-06-03 12:00:00.000000]]
  end

  test "clear removes every cutoff of the organization" do
    org_id = UUID.uuid4()
    other_org_id = UUID.uuid4()

    :ok = Watermarks.record(org_id, ~N[2025-06-01 12:00:00.000000], 15)
    :ok = Watermarks.record(other_org_id, ~N[2025-06-01 12:00:00.000000], 15)
    :ok = Watermarks.clear(org_id)

    assert cutoffs(org_id) == []
    assert length(cutoffs(other_org_id)) == 1
  end

  defp make_effective(org_id) do
    past = NaiveDateTime.add(NaiveDateTime.utc_now(), -3600, :second)

    from(w in Watermarks, where: w.organization_id == ^org_id)
    |> EctoRepo.update_all(set: [effective_at: past])
  end

  defp cutoffs(org_id) do
    from(w in Watermarks,
      where: w.organization_id == ^org_id,
      order_by: w.cutoff,
      select: w.cutoff
    )
    |> EctoRepo.all()
  end
end
