defmodule InternalApi.InstanceConfig.State do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.InstanceConfig.State",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:STATE_UNSPECIFIED, 0)
  field(:STATE_EMPTY, 1)
  field(:STATE_CONFIGURED, 2)
  field(:STATE_WITH_ERRORS, 3)
end

defmodule InternalApi.InstanceConfig.ConfigType do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.InstanceConfig.ConfigType",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:CONFIG_TYPE_UNSPECIFIED, 0)
  field(:CONFIG_TYPE_GITHUB_APP, 1)
  field(:CONFIG_TYPE_INSTALLATION_DEFAULTS, 2)
  field(:CONFIG_TYPE_BITBUCKET_APP, 3)
  field(:CONFIG_TYPE_GITLAB_APP, 4)
end

defmodule InternalApi.InstanceConfig.Config do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.InstanceConfig.Config",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:type, 1, type: InternalApi.InstanceConfig.ConfigType, enum: true)
  field(:fields, 2, repeated: true, type: InternalApi.InstanceConfig.ConfigField)
  field(:state, 3, type: InternalApi.InstanceConfig.State, enum: true)

  field(:instruction_fields, 4,
    repeated: true,
    type: InternalApi.InstanceConfig.ConfigField,
    json_name: "instructionFields"
  )
end

defmodule InternalApi.InstanceConfig.ListConfigsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.InstanceConfig.ListConfigsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:types, 1, repeated: true, type: InternalApi.InstanceConfig.ConfigType, enum: true)
end

defmodule InternalApi.InstanceConfig.ListConfigsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.InstanceConfig.ListConfigsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:configs, 1, repeated: true, type: InternalApi.InstanceConfig.Config)
end

defmodule InternalApi.InstanceConfig.ConfigField do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.InstanceConfig.ConfigField",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:key, 1, type: :bytes)
  field(:value, 2, type: :bytes)
end

defmodule InternalApi.InstanceConfig.ModifyConfigRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.InstanceConfig.ModifyConfigRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:config, 1, type: InternalApi.InstanceConfig.Config)
end

defmodule InternalApi.InstanceConfig.ModifyConfigResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.InstanceConfig.ModifyConfigResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3
end

defmodule InternalApi.InstanceConfig.ConfigModified do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.InstanceConfig.ConfigModified",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:type, 1, type: InternalApi.InstanceConfig.ConfigType, enum: true)
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.InstanceConfig.InstanceConfigService.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.InstanceConfig.InstanceConfigService",
    protoc_gen_elixir_version: "0.17.1"

  rpc(
    :ListConfigs,
    InternalApi.InstanceConfig.ListConfigsRequest,
    InternalApi.InstanceConfig.ListConfigsResponse
  )

  rpc(
    :ModifyConfig,
    InternalApi.InstanceConfig.ModifyConfigRequest,
    InternalApi.InstanceConfig.ModifyConfigResponse
  )
end

defmodule InternalApi.InstanceConfig.InstanceConfigService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.InstanceConfig.InstanceConfigService.Service
end
