defmodule Guard.PoolQueueTest do
  use ExUnit.Case, async: false

  @options [:hostname, :username, :password, :database, :queue_target, :queue_interval]

  # Three callers share one connection, so each query waits for about 200 ms
  test "queries wait for a connection when all of them are in use for a while" do
    refused =
      [Guard.Repo, Guard.FrontRepo, Guard.InstanceConfigRepo]
      |> Enum.flat_map(fn repo ->
        options = [pool_size: 1] ++ Keyword.take(repo.config(), @options)
        pool = start_supervised!({Postgrex, options}, id: repo)
        for _ <- 1..3, do: Task.async(fn -> for _ <- 1..8, do: {repo, query(pool)} end)
      end)
      |> Task.await_many(20_000)
      |> List.flatten()
      |> Enum.reject(&match?({_repo, {:ok, _}}, &1))

    assert refused == []
  end

  defp query(pool), do: Postgrex.query(pool, "SELECT pg_sleep(0.1)", [])
end
