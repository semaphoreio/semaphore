defmodule InternalApi.Loghub2.TokenType do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Loghub2.TokenType",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:PULL, 0)
  field(:PUSH, 1)
end

defmodule InternalApi.Loghub2.GenerateTokenRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Loghub2.GenerateTokenRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:job_id, 1, type: :string, json_name: "jobId")
  field(:type, 2, type: InternalApi.Loghub2.TokenType, enum: true)
  field(:duration, 3, type: :uint32)
end

defmodule InternalApi.Loghub2.GenerateTokenResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Loghub2.GenerateTokenResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:token, 1, type: :string)
  field(:type, 2, type: InternalApi.Loghub2.TokenType, enum: true)
end

defmodule InternalApi.Loghub2.Loghub2.Service do
  @moduledoc false

  use GRPC.Service, name: "InternalApi.Loghub2.Loghub2", protoc_gen_elixir_version: "0.17.1"

  rpc(
    :GenerateToken,
    InternalApi.Loghub2.GenerateTokenRequest,
    InternalApi.Loghub2.GenerateTokenResponse
  )
end

defmodule InternalApi.Loghub2.Loghub2.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Loghub2.Loghub2.Service
end
