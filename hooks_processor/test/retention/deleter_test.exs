defmodule HooksProcessor.Retention.DeleterTest do
  use ExUnit.Case

  alias HooksProcessor.EctoRepo, as: Repo
  alias HooksProcessor.Hooks.Model.Hooks
  alias HooksProcessor.Retention.Deleter
  alias Support.RetentionFixtures, as: Fixtures

  setup do
    Fixtures.truncate()
    config = Application.fetch_env!(:hooks_processor, Deleter)
    on_exit(fn -> Application.put_env(:hooks_processor, Deleter, config) end)

    :ok
  end

  defp expired_hook do
    Fixtures.insert_hook(UUID.uuid4(), expires_at: NaiveDateTime.add(NaiveDateTime.utc_now(), -60, :second))
  end

  test "is not started unless it is switched on" do
    assert Process.whereis(Deleter) == nil
    assert Process.whereis(HooksProcessor.Retention.PolicyConsumer) == nil
  end

  test "delete_batch/1 deletes up to a batch of expired hooks" do
    hooks = for _ <- 1..3, do: expired_hook()

    assert :ok = Deleter.delete_batch(2)

    assert hooks |> Enum.map(&Repo.get(Hooks, &1)) |> Enum.count(&is_nil/1) == 2
  end

  test "deletes expired hooks on every tick" do
    Application.put_env(:hooks_processor, Deleter, sleep_period_sec: 0, batch_size: 100)
    hook = expired_hook()

    start_supervised!(Deleter)

    assert Test.Helpers.assert_finished_for_less_than(__MODULE__, :wait_until_deleted, [hook], 5_000)
  end

  def wait_until_deleted(hook) do
    if Repo.get(Hooks, hook) do
      :timer.sleep(50)
      wait_until_deleted(hook)
    else
      true
    end
  end
end
