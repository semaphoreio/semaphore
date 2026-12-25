defmodule Semaphore.Secrets.V1beta.Secret.OrgConfig.ProjectsAccess do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.secrets.v1beta.Secret.OrgConfig.ProjectsAccess",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :ALL, 0
  field :ALLOWED, 1
  field :NONE, 2
end

defmodule Semaphore.Secrets.V1beta.Secret.OrgConfig.JobAttachAccess do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.secrets.v1beta.Secret.OrgConfig.JobAttachAccess",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :JOB_ATTACH_YES, 0
  field :JOB_ATTACH_NO, 2
end

defmodule Semaphore.Secrets.V1beta.Secret.OrgConfig.JobDebugAccess do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.secrets.v1beta.Secret.OrgConfig.JobDebugAccess",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :JOB_DEBUG_YES, 0
  field :JOB_DEBUG_NO, 2
end

defmodule Semaphore.Secrets.V1beta.ListSecretsRequest.Order do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.secrets.v1beta.ListSecretsRequest.Order",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :BY_NAME_ASC, 0
  field :BY_CREATE_TIME_ASC, 1
end

defmodule Semaphore.Secrets.V1beta.Secret.Metadata do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.Secret.Metadata",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :name, 1, type: :string
  field :id, 2, type: :string
  field :create_time, 3, type: :int64, json_name: "createTime"
  field :update_time, 4, type: :int64, json_name: "updateTime"
  field :checkout_at, 5, type: :int64, json_name: "checkoutAt"
  field :content_included, 6, type: :bool, json_name: "contentIncluded"
end

defmodule Semaphore.Secrets.V1beta.Secret.EnvVar do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.Secret.EnvVar",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :name, 1, type: :bytes
  field :value, 2, type: :bytes
end

defmodule Semaphore.Secrets.V1beta.Secret.File do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.Secret.File",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :path, 1, type: :bytes
  field :content, 2, type: :bytes
end

defmodule Semaphore.Secrets.V1beta.Secret.Data do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.Secret.Data",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :env_vars, 1,
    repeated: true,
    type: Semaphore.Secrets.V1beta.Secret.EnvVar,
    json_name: "envVars"

  field :files, 2, repeated: true, type: Semaphore.Secrets.V1beta.Secret.File
end

defmodule Semaphore.Secrets.V1beta.Secret.OrgConfig do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.Secret.OrgConfig",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :projects_access, 1,
    type: Semaphore.Secrets.V1beta.Secret.OrgConfig.ProjectsAccess,
    json_name: "projectsAccess",
    enum: true

  field :project_ids, 2, repeated: true, type: :string, json_name: "projectIds"

  field :debug_access, 3,
    type: Semaphore.Secrets.V1beta.Secret.OrgConfig.JobDebugAccess,
    json_name: "debugAccess",
    enum: true

  field :attach_access, 4,
    type: Semaphore.Secrets.V1beta.Secret.OrgConfig.JobAttachAccess,
    json_name: "attachAccess",
    enum: true
end

defmodule Semaphore.Secrets.V1beta.Secret do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.Secret",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :metadata, 1, type: Semaphore.Secrets.V1beta.Secret.Metadata
  field :data, 2, type: Semaphore.Secrets.V1beta.Secret.Data
  field :org_config, 3, type: Semaphore.Secrets.V1beta.Secret.OrgConfig, json_name: "orgConfig"
end

defmodule Semaphore.Secrets.V1beta.ListSecretsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.ListSecretsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :page_size, 1, type: :int32, json_name: "pageSize"
  field :page_token, 2, type: :string, json_name: "pageToken"
  field :order, 3, type: Semaphore.Secrets.V1beta.ListSecretsRequest.Order, enum: true
end

defmodule Semaphore.Secrets.V1beta.ListSecretsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.ListSecretsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secrets, 1, repeated: true, type: Semaphore.Secrets.V1beta.Secret
  field :next_page_token, 2, type: :string, json_name: "nextPageToken"
end

defmodule Semaphore.Secrets.V1beta.GetSecretRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.GetSecretRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secret_id_or_name, 1, type: :string, json_name: "secretIdOrName"
end

defmodule Semaphore.Secrets.V1beta.UpdateSecretRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.UpdateSecretRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secret_id_or_name, 1, type: :string, json_name: "secretIdOrName"
  field :secret, 2, type: Semaphore.Secrets.V1beta.Secret
end

defmodule Semaphore.Secrets.V1beta.DeleteSecretRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.DeleteSecretRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :secret_id_or_name, 1, type: :string, json_name: "secretIdOrName"
end

defmodule Semaphore.Secrets.V1beta.Empty do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.secrets.v1beta.Empty",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3
end

defmodule Semaphore.Secrets.V1beta.SecretsApi.Service do
  @moduledoc false

  use GRPC.Service,
    name: "semaphore.secrets.v1beta.SecretsApi",
    protoc_gen_elixir_version: "0.17.1"

  rpc :ListSecrets,
      Semaphore.Secrets.V1beta.ListSecretsRequest,
      Semaphore.Secrets.V1beta.ListSecretsResponse

  rpc :GetSecret, Semaphore.Secrets.V1beta.GetSecretRequest, Semaphore.Secrets.V1beta.Secret

  rpc :CreateSecret, Semaphore.Secrets.V1beta.Secret, Semaphore.Secrets.V1beta.Secret

  rpc :UpdateSecret, Semaphore.Secrets.V1beta.UpdateSecretRequest, Semaphore.Secrets.V1beta.Secret

  rpc :DeleteSecret, Semaphore.Secrets.V1beta.DeleteSecretRequest, Semaphore.Secrets.V1beta.Empty
end

defmodule Semaphore.Secrets.V1beta.SecretsApi.Stub do
  @moduledoc false

  use GRPC.Stub, service: Semaphore.Secrets.V1beta.SecretsApi.Service
end
