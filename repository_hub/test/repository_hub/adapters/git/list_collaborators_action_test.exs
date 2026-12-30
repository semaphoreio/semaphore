defmodule RepositoryHub.Server.Git.ListCollaboratorsActionTest do
  @moduledoc false
  use RepositoryHub.ServerActionCase, async: false

  alias RepositoryHub.{InternalApiFactory, RepositoryModelFactory, Server}

  describe "Git ListCollaboratorsAction" do
    # RBAC skips a project on FAILED_PRECONDITION. Any other error makes it retry
    # the refresh, and an empty list makes it remove the project's collaborators.
    test "replies FAILED_PRECONDITION" do
      repository = RepositoryModelFactory.git_repo()
      request = InternalApiFactory.list_collaborators_request(repository_id: repository.id, page_token: "")

      error =
        assert_raise GRPC.RPCError, fn ->
          Server.list_collaborators(request, %GRPC.Server.Stream{})
        end

      assert error.status == GRPC.Status.failed_precondition()
      assert error.message == "Listing collaborators is not supported for generic Git repositories."
    end
  end
end
