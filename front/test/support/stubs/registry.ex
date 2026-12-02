defmodule Support.Stubs.Registry do
  alias Support.Stubs.{DB, UUID}

  @default_limit 100
  @host "registry.example.test"

  def init do
    DB.add_table(:registry_repositories, [
      :id,
      :organization_id,
      :name,
      :state,
      :created_by,
      :created_at
    ])

    DB.add_table(:registry_settings, [:id, :limit])

    __MODULE__.Grpc.init()
  end

  def create(organization_id, name, opts \\ []) do
    DB.insert(:registry_repositories, %{
      id: UUID.gen(),
      organization_id: organization_id,
      name: name,
      state: Keyword.get(opts, :state, :READY),
      created_by: Keyword.get(opts, :created_by, ""),
      created_at: Keyword.get(opts, :created_at, 1_764_000_000)
    })
  end

  def set_limit(limit), do: DB.upsert(:registry_settings, %{id: :limit, limit: limit})

  def limit do
    case DB.find(:registry_settings, :limit) do
      nil -> @default_limit
      %{limit: limit} -> limit
    end
  end

  def uri(organization_id, name), do: "#{@host}/repos/#{organization_id}/#{name}"

  defmodule Grpc do
    alias InternalApi.Registry, as: API
    alias Support.Stubs.Registry

    def init do
      GrpcMock.stub(RegistryMock, :list_repositories, &__MODULE__.list_repositories/2)
      GrpcMock.stub(RegistryMock, :create_repository, &__MODULE__.create_repository/2)
      GrpcMock.stub(RegistryMock, :delete_repository, &__MODULE__.delete_repository/2)
    end

    def list_repositories(request, _stream) do
      API.ListRepositoriesResponse.new(
        status: status(:OK),
        repositories: request.organization_id |> repositories() |> Enum.map(&to_api/1),
        limit: Registry.limit()
      )
    end

    def create_repository(request, _stream) do
      existing = repositories(request.organization_id)

      cond do
        length(existing) >= Registry.limit() ->
          API.CreateRepositoryResponse.new(
            status: status(:BAD_PARAM, "The organization has reached its limit of repositories")
          )

        Enum.any?(existing, &(&1.name == request.name)) ->
          API.CreateRepositoryResponse.new(
            status: status(:BAD_PARAM, "A repository with this name already exists")
          )

        true ->
          repository =
            Registry.create(request.organization_id, request.name,
              created_by: request.requester_id
            )

          API.CreateRepositoryResponse.new(status: status(:OK), repository: to_api(repository))
      end
    end

    def delete_repository(request, _stream) do
      case Enum.find(repositories(request.organization_id), &(&1.name == request.name)) do
        nil ->
          API.DeleteRepositoryResponse.new(
            status: status(:BAD_PARAM, "No repository with this name")
          )

        repository ->
          DB.delete(:registry_repositories, repository.id)
          API.DeleteRepositoryResponse.new(status: status(:OK))
      end
    end

    defp repositories(organization_id),
      do: DB.filter(:registry_repositories, organization_id: organization_id)

    defp to_api(repository) do
      API.Repository.new(
        name: repository.name,
        full_name: "repos/#{repository.organization_id}/#{repository.name}",
        uri: Registry.uri(repository.organization_id, repository.name),
        state: API.Repository.State.value(repository.state),
        created_at: Google.Protobuf.Timestamp.new(seconds: repository.created_at),
        created_by: repository.created_by
      )
    end

    defp status(code, message \\ ""),
      do:
        InternalApi.ResponseStatus.new(
          code: InternalApi.ResponseStatus.Code.value(code),
          message: message
        )
  end
end
