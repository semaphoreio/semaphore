defmodule RepositoryHub.Server.Bitbucket.GetFileActionTest do
  @moduledoc false
  use RepositoryHub.ServerActionCase, async: false

  alias RepositoryHub.Adapters
  alias RepositoryHub.Server.GetFileAction
  alias RepositoryHub.{BitbucketClient, BitbucketClientFactory, InternalApiFactory, RepositoryModelFactory, UserClient}
  alias InternalApi.Repository.GetFileResponse

  import Mock

  setup_with_mocks(BitbucketClientFactory.mocks()) do
    repository = RepositoryModelFactory.bitbucket_repo()

    %{
      adapter: Adapters.bitbucket(),
      request: InternalApiFactory.get_file_request(repository_id: repository.id, path: ".semaphore/semaphore.yml")
    }
  end

  describe "Bitbucket GetFileAction" do
    test "returns the file when the owner's token is valid", %{adapter: adapter, request: request} do
      with_mock(BitbucketClient, get_file: fn _, _ -> {:ok, "Y29udGVudA=="} end) do
        assert {:ok, %GetFileResponse{file: file}} = GetFileAction.execute(adapter, request)
        assert file.path == ".semaphore/semaphore.yml"
        assert file.content == "Y29udGVudA=="
      end
    end

    test "keeps a missing file as not found", %{adapter: adapter, request: request} do
      not_found = %{status: GRPC.Status.not_found(), message: "File not found"}

      with_mock(BitbucketClient, get_file: fn _, _ -> {:error, not_found} end) do
        assert {:error, ^not_found} = GetFileAction.execute(adapter, request)
      end
    end

    test "a missing or dead owner grant is not found and asks the owner to reconnect",
         %{adapter: adapter, request: request} do
      with_token_error("Token for not found.", fn ->
        assert {:error, %{status: status, message: message}} = GetFileAction.execute(adapter, request)
        assert status == GRPC.Status.not_found()
        assert message =~ "Bitbucket connection of the project owner"
        assert message =~ "reconnect Bitbucket"
        assert_not_called(BitbucketClient.get_file(:_, :_))
      end)
    end

    test "a transient token failure stays retryable and names Bitbucket", %{adapter: adapter, request: request} do
      with_token_error("Token temporarily unavailable, please retry.", fn ->
        assert {:error, %{status: status, message: message}} = GetFileAction.execute(adapter, request)
        assert status == GRPC.Status.unavailable()
        assert message =~ "Bitbucket may be unavailable"
        assert_not_called(BitbucketClient.get_file(:_, :_))
      end)
    end

    test "other token lookup errors pass through unchanged", %{adapter: adapter, request: request} do
      with_token_error("timeout", fn ->
        assert {:error, "timeout"} = GetFileAction.execute(adapter, request)
      end)
    end
  end

  defp with_token_error(message, fun) do
    with_mock(UserClient, [:passthrough],
      describe: fn user_id -> {:ok, %{user_id: user_id, user: %{creation_source: :NOT_SET}}} end,
      get_repository_token: fn _integration_type, _user_id -> {:error, message} end
    ) do
      fun.()
    end
  end
end
