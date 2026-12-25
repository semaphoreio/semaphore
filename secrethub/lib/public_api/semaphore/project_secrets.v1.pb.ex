defmodule Semaphore.ProjectSecrets.V1.ListSecretsRequest.Order do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.project_secrets.v1.ListSecretsRequest.Order",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :BY_NAME_ASC, 0
  field :BY_CREATE_TIME_ASC, 1
end

defmodule Semaphore.ProjectSecrets.V1.Secret.Metadata do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.Secret.Metadata",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :name, 1, type: :string
  field :id, 2, type: :string
  field :create_time, 3, type: :int64, json_name: "createTime"
  field :update_time, 4, type: :int64, json_name: "updateTime"
  field :checkout_at, 5, type: :int64, json_name: "checkoutAt"
  field :project_id_or_name, 6, type: :string, json_name: "projectIdOrName"
  field :content_included, 7, type: :bool, json_name: "contentIncluded"
end

defmodule Semaphore.ProjectSecrets.V1.Secret.EnvVar do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.Secret.EnvVar",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :name, 1, type: :bytes
  field :value, 2, type: :bytes
end

defmodule Semaphore.ProjectSecrets.V1.Secret.File do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.Secret.File",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :path, 1, type: :bytes
  field :content, 2, type: :bytes
end

defmodule Semaphore.ProjectSecrets.V1.Secret.Data do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.Secret.Data",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :env_vars, 1,
    repeated: true,
    type: Semaphore.ProjectSecrets.V1.Secret.EnvVar,
    json_name: "envVars"

  field :files, 2, repeated: true, type: Semaphore.ProjectSecrets.V1.Secret.File
end

defmodule Semaphore.ProjectSecrets.V1.Secret do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.Secret",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :metadata, 1, type: Semaphore.ProjectSecrets.V1.Secret.Metadata
  field :data, 2, type: Semaphore.ProjectSecrets.V1.Secret.Data
end

defmodule Semaphore.ProjectSecrets.V1.ListSecretsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.ListSecretsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :page_size, 1, type: :int32, json_name: "pageSize"
  field :page_token, 2, type: :string, json_name: "pageToken"
  field :order, 3, type: Semaphore.ProjectSecrets.V1.ListSecretsRequest.Order, enum: true
  field :project_id_or_name, 4, type: :string, json_name: "projectIdOrName"
end

defmodule Semaphore.ProjectSecrets.V1.ListSecretsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.ListSecretsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secrets, 1, repeated: true, type: Semaphore.ProjectSecrets.V1.Secret
  field :next_page_token, 2, type: :string, json_name: "nextPageToken"
end

defmodule Semaphore.ProjectSecrets.V1.GetSecretRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.GetSecretRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secret_id_or_name, 1, type: :string, json_name: "secretIdOrName"
  field :project_id_or_name, 2, type: :string, json_name: "projectIdOrName"
end

defmodule Semaphore.ProjectSecrets.V1.UpdateSecretRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.UpdateSecretRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secret_id_or_name, 1, type: :string, json_name: "secretIdOrName"
  field :project_id_or_name, 2, type: :string, json_name: "projectIdOrName"
  field :secret, 3, type: Semaphore.ProjectSecrets.V1.Secret
end

defmodule Semaphore.ProjectSecrets.V1.DeleteSecretRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.DeleteSecretRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secret_id_or_name, 1, type: :string, json_name: "secretIdOrName"
  field :project_id_or_name, 2, type: :string, json_name: "projectIdOrName"
end

defmodule Semaphore.ProjectSecrets.V1.Empty do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.project_secrets.v1.Empty",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3
end

defmodule Semaphore.ProjectSecrets.V1.ProjectSecretsApi.Service do
  @moduledoc false

  use GRPC.Service,
    name: "semaphore.project_secrets.v1.ProjectSecretsApi",
    protoc_gen_elixir_version: "0.17.1"

  rpc :ListSecrets,
      Semaphore.ProjectSecrets.V1.ListSecretsRequest,
      Semaphore.ProjectSecrets.V1.ListSecretsResponse

  rpc :GetSecret, Semaphore.ProjectSecrets.V1.GetSecretRequest, Semaphore.ProjectSecrets.V1.Secret

  rpc :CreateSecret, Semaphore.ProjectSecrets.V1.Secret, Semaphore.ProjectSecrets.V1.Secret

  rpc :UpdateSecret,
      Semaphore.ProjectSecrets.V1.UpdateSecretRequest,
      Semaphore.ProjectSecrets.V1.Secret

  rpc :DeleteSecret,
      Semaphore.ProjectSecrets.V1.DeleteSecretRequest,
      Semaphore.ProjectSecrets.V1.Empty
end

defmodule Semaphore.ProjectSecrets.V1.ProjectSecretsApi.Stub do
  @moduledoc false

  use GRPC.Stub, service: Semaphore.ProjectSecrets.V1.ProjectSecretsApi.Service
end
