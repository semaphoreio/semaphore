defmodule BranchHub.Repo.Test do
  use ExUnit.Case

  alias BranchHub.Repo

  # Callers have time limits of their own, so they must get the error before those end.
  # One query waits two to three intervals of the pool, depending on when it comes.
  test "two queries in a row that get no connection fail within six and a half seconds" do
    pool = start_supervised!({Repo, name: nil, pool: DBConnection.ConnectionPool, pool_size: 1})
    Repo.put_dynamic_repo(pool)
    holder = hold_the_only_connection(pool)

    {microseconds, results} =
      :timer.tc(fn -> [Repo.query("SELECT 1"), Repo.query("SELECT 1")] end)

    send(holder.pid, :release)
    Task.await(holder)

    for result <- results do
      assert {:error, %DBConnection.ConnectionError{reason: :queue_timeout}} = result
    end

    assert microseconds < 6_500_000
  end

  defp hold_the_only_connection(pool) do
    test = self()

    holder =
      Task.async(fn ->
        Repo.put_dynamic_repo(pool)

        Repo.checkout(fn ->
          send(test, :taken)

          receive do
            :release -> :ok
          end
        end)
      end)

    assert_receive :taken, 5_000
    holder
  end
end
