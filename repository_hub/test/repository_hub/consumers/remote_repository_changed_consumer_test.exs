defmodule RepositoryHub.RemoteRepositoryChangedConsumerTest do
  @moduledoc """
  The consumer on its real queue: a message from the broker updates the repository.
  """

  use RepositoryHub.ServerActionCase, async: false

  import ExUnit.CaptureLog
  import Mock

  alias InternalApi.Repository.RemoteRepositoryChanged
  alias RepositoryHub.{GithubClientFactory, Model, RepositoryModelFactory}

  setup_with_mocks(GithubClientFactory.mocks()) do
    :ok
  end

  test "a message brings the repository up to date" do
    repository = RepositoryModelFactory.githubapp_repo(remote_id: "0")
    assert repository.url == "http://github.com/dummy/repository.git"

    publish(repository_id: repository.id, remote_id: "0")

    assert eventually(fn -> up_to_date?(repository) end)
  end

  test "a message for an unknown repository is confirmed, and the next one is handled" do
    repository = RepositoryModelFactory.githubapp_repo()
    unknown = Ecto.UUID.generate()

    log =
      capture_log(fn ->
        publish(repository_id: unknown)
        publish(repository_id: repository.id)
        assert eventually(fn -> up_to_date?(repository) end)
      end)

    assert log =~ "[RemoteRepositoryChanged] repository_id: #{unknown}: Error during Repository lookup"
    assert length(String.split(log, "repository_id: #{unknown}: Start")) == 2
  end

  defp publish(fields) do
    message = RemoteRepositoryChanged |> struct!(fields) |> RemoteRepositoryChanged.encode()

    Tackle.publish(message,
      url: Application.fetch_env!(:repository_hub, :amqp_url),
      exchange: "repository_exchange",
      routing_key: "remote_repository_changed"
    )
  end

  # The consumer holds the connection of the test while it works: a busy one means "not yet".
  defp up_to_date?(repository) do
    match?({:ok, %{url: "git@github.com:dummy/repository.git"}}, Model.RepositoryQuery.get_by_id(repository.id))
  end

  defp eventually(check, attempts \\ 100) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
