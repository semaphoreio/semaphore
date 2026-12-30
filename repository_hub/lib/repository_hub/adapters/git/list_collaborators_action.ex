defimpl RepositoryHub.Server.ListCollaboratorsAction, for: RepositoryHub.GitAdapter do
  alias RepositoryHub.{Toolkit, Validator}
  import Toolkit

  # A plain Git server has no API to ask who can access a repository. Don't reply with
  # an empty list instead: callers would take it as "nobody has access".
  @impl true
  def execute(_adapter, _request, _stream) do
    fail_with(:precondition, "Listing collaborators is not supported for generic Git repositories.")
  end

  @impl true
  def validate(_adapter, request) do
    request
    |> Validator.validate(chain: [{:from!, :repository_id}, :is_uuid])
  end
end
