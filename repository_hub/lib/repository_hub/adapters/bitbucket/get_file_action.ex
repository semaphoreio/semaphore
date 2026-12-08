defimpl RepositoryHub.Server.GetFileAction, for: RepositoryHub.BitbucketAdapter do
  alias RepositoryHub.{
    BitbucketAdapter,
    BitbucketClient,
    Toolkit,
    Validator
  }

  alias InternalApi.Repository.{GetFileResponse, File}
  import Toolkit

  # guard answers GetRepositoryToken with these exact messages
  # (guard/lib/guard/grpc_servers/user_server.ex, handle_token_error/3).
  @token_missing "Token for not found."
  @token_unavailable "Token temporarily unavailable"

  @owner_must_reconnect "The Bitbucket connection of the project owner is not valid anymore. " <>
                          "The project owner must reconnect Bitbucket under Account settings > Repository access, " <>
                          "then start a new workflow."

  @bitbucket_unavailable "Semaphore could not get a Bitbucket access token for the project owner. " <>
                           "Bitbucket may be unavailable. If this keeps happening, the project owner should " <>
                           "reconnect Bitbucket under Account settings > Repository access."

  @impl true
  def execute(adapter, request) do
    adapter
    |> BitbucketAdapter.multi(request.repository_id)
    |> RepositoryHub.Repo.transaction()
    |> explain_token_error()
    |> unwrap(fn context ->
      # Bitbucket requires a ref in the URL path, so fall back to the stored default branch
      commit_sha =
        if request.commit_sha == "",
          do: context.repository.default_branch,
          else: request.commit_sha

      BitbucketClient.get_file(
        %{
          repo_owner: context.repository.owner,
          repo_name: context.repository.name,
          commit_sha: commit_sha,
          path: request.path
        },
        token: context.bitbucket_token
      )
    end)
    |> unwrap(fn file ->
      %GetFileResponse{file: %File{path: request.path, content: file}}
      |> wrap()
    end)
  end

  # A missing or dead owner grant stays broken until the owner reconnects:
  # answer NOT_FOUND so callers stop retrying. A transient token failure
  # stays retryable (UNAVAILABLE). Both say what is wrong and who can fix it.
  # Note: guard also answers "Token for not found." from its catch-all
  # handle_token_error/3 for unexpected errors, so those fail the pipeline at
  # once with the reconnect text too. A missing Bitbucket integration is a
  # different answer ("Integration 'BITBUCKET' not found.") and passes through.
  defp explain_token_error({:error, :bitbucket_token, @token_missing, _changes}),
    do: fail_with(:not_found, @owner_must_reconnect)

  defp explain_token_error({:error, :bitbucket_token, @token_unavailable <> _, _changes}),
    do: fail_with(:unavailable, @bitbucket_unavailable)

  defp explain_token_error(result), do: result

  @impl true
  def validate(_adapter, request) do
    request
    |> Validator.validate(
      all: [
        chain: [{:from!, :repository_id}, :is_uuid],
        chain: [{:from!, :commit_sha}, any: [:is_sha, :is_string]],
        chain: [{:from!, :path}, :is_file_path]
      ]
    )
  end
end
