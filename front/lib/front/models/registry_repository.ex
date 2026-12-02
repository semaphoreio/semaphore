defmodule Front.Models.RegistryRepository do
  @moduledoc """
  An organization's container registry repositories. Jobs can push only to
  repositories created here.
  """
  require Logger

  alias InternalApi.Registry.{
    CreateRepositoryRequest,
    DeleteRepositoryRequest,
    ListRepositoriesRequest
  }

  alias InternalApi.Registry.RegistryService.Stub

  defstruct [:name, :full_name, :uri, :state, :created_at, :created_by]

  @type t :: %__MODULE__{
          name: String.t(),
          full_name: String.t(),
          uri: String.t(),
          state: :READY | :CREATING | :DELETING,
          created_at: DateTime.t() | nil,
          created_by: String.t() | nil
        }

  @type error ::
          :unavailable
          | {:rejected, String.t()}
          | {:invalid, String.t()}

  @timeout 30_000
  @name_part ~r/\A[a-z0-9]+(?:[._-][a-z0-9]+)*\z/
  @max_name_length 256

  @doc "Whether this installation is connected to the registry API."
  @spec enabled?() :: boolean()
  def enabled?, do: endpoint() not in [nil, ""]

  @doc "The browser pattern for a repository name, same rules as `validate_name/1`."
  def name_pattern,
    do: "[a-z0-9]+([._\\-][a-z0-9]+)*(/[a-z0-9]+([._\\-][a-z0-9]+)*)*"

  @doc """
  Lowercase letters and digits, separated by single dots, dashes or
  underscores, in parts joined by single slashes.
  """
  @spec validate_name(String.t()) :: :ok | {:error, {:invalid, String.t()}}
  def validate_name(name) when is_binary(name) do
    cond do
      name == "" ->
        {:error, {:invalid, "Enter a repository name."}}

      String.length(name) > @max_name_length ->
        {:error, {:invalid, "The name is too long."}}

      not Enum.all?(String.split(name, "/"), &Regex.match?(@name_part, &1)) ->
        {:error,
         {:invalid,
          "Use lowercase letters and digits, separated by single dots, dashes or underscores, in parts joined by single slashes."}}

      true ->
        :ok
    end
  end

  def validate_name(_name), do: validate_name("")

  @spec list(String.t()) ::
          {:ok, %{repositories: [t()], limit: non_neg_integer()}} | {:error, error()}
  def list(organization_id) do
    request = ListRepositoriesRequest.new(organization_id: organization_id)

    with {:ok, response} <- call(:list, &Stub.list_repositories/3, request),
         :ok <- check_status(response.status) do
      {:ok,
       %{
         repositories: Enum.map(response.repositories, &from_api/1),
         limit: response.limit || 0
       }}
    end
  end

  @spec create(String.t(), String.t(), String.t()) :: {:ok, t()} | {:error, error()}
  def create(organization_id, name, requester_id) do
    request =
      CreateRepositoryRequest.new(
        organization_id: organization_id,
        name: name,
        requester_id: requester_id
      )

    with :ok <- validate_name(name),
         {:ok, response} <- call(:create, &Stub.create_repository/3, request),
         :ok <- check_status(response.status) do
      {:ok, from_api(response.repository)}
    end
  end

  @spec delete(String.t(), String.t(), String.t()) :: :ok | {:error, error()}
  def delete(organization_id, name, requester_id) do
    request =
      DeleteRepositoryRequest.new(
        organization_id: organization_id,
        name: name,
        requester_id: requester_id
      )

    with :ok <- validate_name(name),
         {:ok, response} <- call(:delete, &Stub.delete_repository/3, request) do
      check_status(response.status)
    end
  end

  defp call(action, func, request) do
    if enabled?() do
      Watchman.benchmark("registry_repositories.#{action}.duration", fn ->
        request
        |> send_request(func)
        |> count(action)
      end)
    else
      {:error, :unavailable}
    end
  end

  defp send_request(request, func) do
    case GRPC.Stub.connect(endpoint()) do
      {:ok, channel} ->
        try do
          func.(channel, request, timeout: @timeout)
        after
          GRPC.Stub.disconnect(channel)
        end

      error ->
        error
    end
  end

  defp count(result = {:ok, _}, action) do
    Watchman.increment("registry_repositories.#{action}.success")
    result
  end

  defp count({:error, reason}, action) do
    Watchman.increment("registry_repositories.#{action}.failure")
    Logger.error("Registry #{action} request failed: #{inspect(reason)}")
    {:error, :unavailable}
  end

  defp check_status(status) do
    if code(status) == :OK,
      do: :ok,
      else: {:error, {:rejected, message(status)}}
  end

  defp code(nil), do: :OK
  defp code(%{code: code}) when is_atom(code), do: code
  defp code(%{code: code}), do: InternalApi.ResponseStatus.Code.key(code)

  defp message(%{message: message}) when is_binary(message) and message != "", do: message
  defp message(_status), do: "The registry could not complete the request."

  defp from_api(repository) do
    %__MODULE__{
      name: repository.name,
      full_name: repository.full_name,
      uri: repository.uri,
      state: state(repository.state),
      created_at: created_at(repository.created_at),
      created_by: blank_to_nil(repository.created_by)
    }
  end

  defp state(state) when is_atom(state) and state != nil, do: state
  defp state(state) when is_integer(state), do: InternalApi.Registry.Repository.State.key(state)
  defp state(_state), do: :READY

  defp created_at(%{seconds: seconds}) when is_integer(seconds) and seconds > 0,
    do: DateTime.from_unix!(seconds)

  defp created_at(_timestamp), do: nil

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp endpoint, do: Application.get_env(:front, :registry_grpc_endpoint)
end
