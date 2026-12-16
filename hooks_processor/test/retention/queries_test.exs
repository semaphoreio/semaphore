defmodule HooksProcessor.Retention.QueriesTest do
  use ExUnit.Case

  alias HooksProcessor.Retention.Queries
  alias Support.RetentionFixtures, as: Fixtures

  setup do
    Fixtures.truncate()
    now = NaiveDateTime.utc_now()

    {:ok,
     %{
       org_id: UUID.uuid4(),
       now: now,
       cutoff: NaiveDateTime.add(now, -400 * 86_400, :second),
       expires_at: NaiveDateTime.add(now, 15 * 86_400, :second)
     }}
  end

  test "the schema used for hook processing does not read expires_at" do
    refute :expires_at in HooksProcessor.Hooks.Model.Hooks.__schema__(:fields)
  end

  describe "mark_expiring/5" do
    test "marks the organization's hooks received before the cutoff", ctx do
      old = Fixtures.insert_hook(ctx.org_id, days_ago: 401)
      recent = Fixtures.insert_hook(ctx.org_id, days_ago: 399)
      other_org = Fixtures.insert_hook(UUID.uuid4(), days_ago: 401)

      assert {1, 0} = Queries.mark_expiring(ctx.org_id, ctx.cutoff, ctx.expires_at, 100, 60_000)

      assert Fixtures.expires_at(old) == ctx.expires_at
      assert Fixtures.expires_at(recent) == nil
      assert Fixtures.expires_at(other_org) == nil
    end

    test "leaves an already marked hook with the date it had", ctx do
      earlier = NaiveDateTime.add(ctx.now, 86_400, :second)
      marked = Fixtures.insert_hook(ctx.org_id, days_ago: 401, expires_at: earlier)

      assert {0, 0} = Queries.mark_expiring(ctx.org_id, ctx.cutoff, ctx.expires_at, 100, 60_000)

      assert Fixtures.expires_at(marked) == earlier
    end

    test "unmarks hooks that a longer retention period keeps", ctx do
      marked = Fixtures.insert_hook(ctx.org_id, days_ago: 399, expires_at: ctx.expires_at)

      assert {0, 1} = Queries.mark_expiring(ctx.org_id, ctx.cutoff, ctx.expires_at, 100, 60_000)

      assert Fixtures.expires_at(marked) == nil
    end

    test "goes through all the hooks when they exceed one batch", ctx do
      for _ <- 1..5, do: Fixtures.insert_hook(ctx.org_id, days_ago: 401)

      assert {5, 0} = Queries.mark_expiring(ctx.org_id, ctx.cutoff, ctx.expires_at, 2, 60_000)
    end

    test "stops after the batch that uses up the time budget and carries on in the next call", ctx do
      for _ <- 1..5, do: Fixtures.insert_hook(ctx.org_id, days_ago: 401)

      assert {2, 0} = Queries.mark_expiring(ctx.org_id, ctx.cutoff, ctx.expires_at, 2, 0)
      assert {3, 0} = Queries.mark_expiring(ctx.org_id, ctx.cutoff, ctx.expires_at, 2, 60_000)
    end
  end

  describe "delete_expired_batch/2" do
    test "deletes expired hooks and keeps the ones not expired yet", ctx do
      expired = Fixtures.insert_hook(ctx.org_id, expires_at: NaiveDateTime.add(ctx.now, -60, :second))
      pending = Fixtures.insert_hook(ctx.org_id, expires_at: NaiveDateTime.add(ctx.now, 60, :second))
      unmarked = Fixtures.insert_hook(ctx.org_id, [])

      assert {:ok, {1, 0}} = Queries.delete_expired_batch(100, ctx.now)

      refute Fixtures.exists?(expired)
      assert Fixtures.exists?(pending)
      assert Fixtures.exists?(unmarked)
    end

    test "keeps a hook that a build still refers to and tries it a day later", ctx do
      in_use = Fixtures.insert_hook(ctx.org_id, expires_at: NaiveDateTime.add(ctx.now, -60, :second))
      Fixtures.insert_build(in_use)

      assert {:ok, {0, 1}} = Queries.delete_expired_batch(100, ctx.now)

      assert Fixtures.expires_at(in_use) == NaiveDateTime.add(ctx.now, 86_400, :second)
      assert {:ok, {0, 0}} = Queries.delete_expired_batch(100, ctx.now)
    end

    test "deletes at most the given number of hooks, oldest expiry first", ctx do
      first = Fixtures.insert_hook(ctx.org_id, expires_at: NaiveDateTime.add(ctx.now, -120, :second))
      second = Fixtures.insert_hook(ctx.org_id, expires_at: NaiveDateTime.add(ctx.now, -60, :second))

      assert {:ok, {1, 0}} = Queries.delete_expired_batch(1, ctx.now)

      refute Fixtures.exists?(first)
      assert Fixtures.exists?(second)
    end
  end
end
