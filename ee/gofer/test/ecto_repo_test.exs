defmodule Gofer.EctoRepoTest do
  use ExUnit.Case, async: false

  @pool_options [:hostname, :username, :password, :database, :queue_target, :queue_interval]

  # Three callers share one connection, so each query waits for about 200 ms.
  test "queries wait for a free connection when all of them are in use for a while" do
    options = Keyword.take(Gofer.EctoRepo.config(), @pool_options)
    pool = start_supervised!({Postgrex, [pool_size: 1] ++ options})

    results =
      1..3
      |> Enum.map(fn _ -> Task.async(fn -> Enum.map(1..8, fn _ -> query(pool) end) end) end)
      |> Task.await_many(20_000)
      |> List.flatten()

    assert Enum.reject(results, &match?({:ok, _}, &1)) == []
  end

  defp query(pool), do: Postgrex.query(pool, "SELECT pg_sleep(0.1)", [])
end
