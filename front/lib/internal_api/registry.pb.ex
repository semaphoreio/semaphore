defmodule InternalApi.Registry.GetCredentialsRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          organization_id: String.t(),
          min_validity_seconds: integer,
          project_id: String.t(),
          job_id: String.t(),
          refresh_validity_seconds: integer
        }
  defstruct [
    :organization_id,
    :min_validity_seconds,
    :project_id,
    :job_id,
    :refresh_validity_seconds
  ]

  field(:organization_id, 1, type: :string)
  field(:min_validity_seconds, 2, type: :int64)
  field(:project_id, 3, type: :string)
  field(:job_id, 4, type: :string)
  field(:refresh_validity_seconds, 5, type: :int64)
end

defmodule InternalApi.Registry.GetCredentialsResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          status: InternalApi.ResponseStatus.t(),
          host: String.t(),
          repository_prefix: String.t(),
          username: String.t(),
          password: String.t(),
          expires_at: Google.Protobuf.Timestamp.t(),
          refresh_token: String.t(),
          refresh_token_expires_at: Google.Protobuf.Timestamp.t()
        }
  defstruct [
    :status,
    :host,
    :repository_prefix,
    :username,
    :password,
    :expires_at,
    :refresh_token,
    :refresh_token_expires_at
  ]

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:host, 2, type: :string)
  field(:repository_prefix, 3, type: :string)
  field(:username, 4, type: :string)
  field(:password, 5, type: :string)
  field(:expires_at, 6, type: Google.Protobuf.Timestamp)
  field(:refresh_token, 7, type: :string)
  field(:refresh_token_expires_at, 8, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Registry.Repository do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          name: String.t(),
          full_name: String.t(),
          uri: String.t(),
          state: integer,
          created_at: Google.Protobuf.Timestamp.t(),
          created_by: String.t()
        }
  defstruct [:name, :full_name, :uri, :state, :created_at, :created_by]

  field(:name, 1, type: :string)
  field(:full_name, 2, type: :string)
  field(:uri, 3, type: :string)
  field(:state, 4, type: InternalApi.Registry.Repository.State, enum: true)
  field(:created_at, 5, type: Google.Protobuf.Timestamp)
  field(:created_by, 6, type: :string)
end

defmodule InternalApi.Registry.Repository.State do
  @moduledoc false
  use Protobuf, enum: true, syntax: :proto3

  field(:READY, 0)
  field(:CREATING, 1)
  field(:DELETING, 2)
end

defmodule InternalApi.Registry.CreateRepositoryRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          organization_id: String.t(),
          name: String.t(),
          requester_id: String.t()
        }
  defstruct [:organization_id, :name, :requester_id]

  field(:organization_id, 1, type: :string)
  field(:name, 2, type: :string)
  field(:requester_id, 3, type: :string)
end

defmodule InternalApi.Registry.CreateRepositoryResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          status: InternalApi.ResponseStatus.t(),
          repository: InternalApi.Registry.Repository.t()
        }
  defstruct [:status, :repository]

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:repository, 2, type: InternalApi.Registry.Repository)
end

defmodule InternalApi.Registry.ListRepositoriesRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          organization_id: String.t()
        }
  defstruct [:organization_id]

  field(:organization_id, 1, type: :string)
end

defmodule InternalApi.Registry.ListRepositoriesResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          status: InternalApi.ResponseStatus.t(),
          repositories: [InternalApi.Registry.Repository.t()],
          limit: integer
        }
  defstruct [:status, :repositories, :limit]

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:repositories, 2, repeated: true, type: InternalApi.Registry.Repository)
  field(:limit, 3, type: :int32)
end

defmodule InternalApi.Registry.DeleteRepositoryRequest do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          organization_id: String.t(),
          name: String.t(),
          requester_id: String.t()
        }
  defstruct [:organization_id, :name, :requester_id]

  field(:organization_id, 1, type: :string)
  field(:name, 2, type: :string)
  field(:requester_id, 3, type: :string)
end

defmodule InternalApi.Registry.DeleteRepositoryResponse do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          status: InternalApi.ResponseStatus.t()
        }
  defstruct [:status]

  field(:status, 1, type: InternalApi.ResponseStatus)
end

defmodule InternalApi.Registry.RegistryService.Service do
  @moduledoc false
  use GRPC.Service, name: "InternalApi.Registry.RegistryService"

  rpc(
    :GetCredentials,
    InternalApi.Registry.GetCredentialsRequest,
    InternalApi.Registry.GetCredentialsResponse
  )

  rpc(
    :CreateRepository,
    InternalApi.Registry.CreateRepositoryRequest,
    InternalApi.Registry.CreateRepositoryResponse
  )

  rpc(
    :ListRepositories,
    InternalApi.Registry.ListRepositoriesRequest,
    InternalApi.Registry.ListRepositoriesResponse
  )

  rpc(
    :DeleteRepository,
    InternalApi.Registry.DeleteRepositoryRequest,
    InternalApi.Registry.DeleteRepositoryResponse
  )
end

defmodule InternalApi.Registry.RegistryService.Stub do
  @moduledoc false
  use GRPC.Stub, service: InternalApi.Registry.RegistryService.Service
end
