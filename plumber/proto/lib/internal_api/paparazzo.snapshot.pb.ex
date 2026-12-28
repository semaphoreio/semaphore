defmodule InternalApi.Paparazzo.PutRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.PutRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :content, 2, type: :bytes
  field :ttl_sec, 3, type: :uint32, json_name: "ttlSec"
end

defmodule InternalApi.Paparazzo.PutResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.PutResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :status, 1, type: Google.Rpc.Status
  field :id, 2, type: :bytes
end

defmodule InternalApi.Paparazzo.GetRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.GetRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :id, 1, type: :bytes
end

defmodule InternalApi.Paparazzo.GetResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.GetResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :status, 1, type: Google.Rpc.Status
  field :content, 2, type: :bytes
end

defmodule InternalApi.Paparazzo.DeleteRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.DeleteRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :id, 1, type: :bytes
end

defmodule InternalApi.Paparazzo.DeleteResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.DeleteResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :status, 1, type: Google.Rpc.Status
  field :content, 2, type: :bytes
end

defmodule InternalApi.Paparazzo.GetFileRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.GetFileRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :id, 1, type: :bytes
  field :path, 2, type: :bytes
end

defmodule InternalApi.Paparazzo.GetFileResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Paparazzo.GetFileResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :status, 1, type: Google.Rpc.Status
  field :content, 2, type: :bytes
end

defmodule InternalApi.Paparazzo.SnapshotService.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.Paparazzo.SnapshotService",
    protoc_gen_elixir_version: "0.17.1"

  rpc :Put, InternalApi.Paparazzo.PutRequest, InternalApi.Paparazzo.PutResponse

  rpc :Get, InternalApi.Paparazzo.GetRequest, InternalApi.Paparazzo.GetResponse

  rpc :Delete, InternalApi.Paparazzo.DeleteRequest, InternalApi.Paparazzo.DeleteResponse

  rpc :GetFile, InternalApi.Paparazzo.GetFileRequest, InternalApi.Paparazzo.GetFileResponse
end

defmodule InternalApi.Paparazzo.SnapshotService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Paparazzo.SnapshotService.Service
end
