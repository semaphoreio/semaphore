defmodule Zebra.Models.RetentionDeletionCursorTest do
  use Zebra.DataCase

  alias Zebra.Models.RetentionDeletionCursor

  @early {~U[2026-01-01 00:00:00Z], "00000000-0000-4000-8000-000000000001"}
  @late {~U[2026-01-02 00:00:00Z], "00000000-0000-4000-8000-000000000002"}

  setup do
    {:ok, org_id: Ecto.UUID.generate()}
  end

  defp age(org_id, seconds) do
    set_at = DateTime.utc_now() |> DateTime.add(-seconds, :second) |> DateTime.truncate(:second)

    from(c in RetentionDeletionCursor, where: c.organization_id == ^org_id)
    |> Zebra.LegacyRepo.update_all(set: [set_at: set_at])

    set_at
  end

  test "there is no cursor before the first batch", ctx do
    assert RetentionDeletionCursor.get(ctx.org_id) == nil
  end

  test "advance stores the cursor", ctx do
    assert :ok = RetentionDeletionCursor.advance(ctx.org_id, @early)
    assert {@early, %DateTime{}} = RetentionDeletionCursor.get(ctx.org_id)
  end

  test "advance never moves the cursor back", ctx do
    RetentionDeletionCursor.advance(ctx.org_id, @late)
    RetentionDeletionCursor.advance(ctx.org_id, @early)

    assert {@late, _set_at} = RetentionDeletionCursor.get(ctx.org_id)
  end

  test "advance orders cursors with the same time by job id", ctx do
    {created_at, _} = @early
    lower = {created_at, "00000000-0000-4000-8000-00000000000a"}
    higher = {created_at, "00000000-0000-4000-8000-00000000000b"}

    RetentionDeletionCursor.advance(ctx.org_id, higher)
    RetentionDeletionCursor.advance(ctx.org_id, lower)

    assert {^higher, _set_at} = RetentionDeletionCursor.get(ctx.org_id)
  end

  test "advance keeps the time the cursor was set", ctx do
    RetentionDeletionCursor.advance(ctx.org_id, @early)
    set_at = age(ctx.org_id, 7200)

    RetentionDeletionCursor.advance(ctx.org_id, @late)

    assert {@late, ^set_at} = RetentionDeletionCursor.get(ctx.org_id)
  end

  test "touch renews the time the cursor was set", ctx do
    RetentionDeletionCursor.advance(ctx.org_id, @early)
    set_at = age(ctx.org_id, 7200)

    assert :ok = RetentionDeletionCursor.touch(ctx.org_id)

    assert {@early, renewed} = RetentionDeletionCursor.get(ctx.org_id)
    assert DateTime.compare(renewed, set_at) == :gt
  end

  test "cursors are kept per organization", ctx do
    RetentionDeletionCursor.advance(ctx.org_id, @early)

    assert RetentionDeletionCursor.get(Ecto.UUID.generate()) == nil
  end
end
