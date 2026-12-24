defmodule RepositoryHub.RemoteIdSyncWorkerTest do
  @moduledoc false
  use RepositoryHub.ServerActionCase, async: false

  import Mock

  alias RepositoryHub.{GithubClientFactory, Model, RemoteIdSyncWorker, RepositoryModelFactory}

  setup_with_mocks(GithubClientFactory.mocks()) do
    :ok
  end

  test "starts paused, works while it is resumed, and stops again" do
    first = RepositoryModelFactory.github_repo(remote_id: nil)
    start_supervised!({RemoteIdSyncWorker, rate_limit_per_minute: 1_200})

    assert RemoteIdSyncWorker.paused?()
    assert RemoteIdSyncWorker.status() == :paused
    Process.sleep(150)
    assert remote_id(first) == nil

    RemoteIdSyncWorker.resume()
    assert RemoteIdSyncWorker.status() == :running
    assert eventually(fn -> synced?(first) end)

    RemoteIdSyncWorker.pause()
    assert RemoteIdSyncWorker.paused?()
    second = RepositoryModelFactory.github_repo(remote_id: nil)
    Process.sleep(150)
    assert remote_id(second) == nil
  end

  test "goes on by itself after a pause with an end" do
    repository = RepositoryModelFactory.github_repo(remote_id: nil)
    start_supervised!({RemoteIdSyncWorker, rate_limit_per_minute: 1_200})

    RemoteIdSyncWorker.pause_for(100)
    assert RemoteIdSyncWorker.paused?()
    assert eventually(fn -> synced?(repository) end)
    refute RemoteIdSyncWorker.paused?()
  end

  defp remote_id(repository) do
    {:ok, repository} = Model.RepositoryQuery.get_by_id(repository.id)
    repository.remote_id
  end

  # The worker holds the connection of the test while it works: a busy one means "not yet".
  defp synced?(repository) do
    match?({:ok, %{remote_id: "" <> _}}, Model.RepositoryQuery.get_by_id(repository.id))
  end

  defp eventually(check, attempts \\ 100) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
