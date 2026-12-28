defmodule InternalApi.Scouter.SignalRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Scouter.SignalRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:context, 1, type: InternalApi.Scouter.Context)
  field(:event_id, 2, type: :bytes, json_name: "eventId")
end

defmodule InternalApi.Scouter.SignalResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Scouter.SignalResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:event, 1, type: InternalApi.Scouter.Event)
end

defmodule InternalApi.Scouter.ListEventsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Scouter.ListEventsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:context, 1, type: InternalApi.Scouter.Context)
  field(:event_ids, 2, repeated: true, type: :bytes, json_name: "eventIds")
end

defmodule InternalApi.Scouter.ListEventsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Scouter.ListEventsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:events, 1, repeated: true, type: InternalApi.Scouter.Event)
end

defmodule InternalApi.Scouter.Context do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Scouter.Context",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:organization_id, 1, type: :bytes, json_name: "organizationId")
  field(:user_id, 2, type: :bytes, json_name: "userId")
  field(:project_id, 3, type: :bytes, json_name: "projectId")
end

defmodule InternalApi.Scouter.Event do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Scouter.Event",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:id, 1, type: :bytes)
  field(:context, 2, type: InternalApi.Scouter.Context)
  field(:occured_at, 3, type: Google.Protobuf.Timestamp, json_name: "occuredAt")
end

defmodule InternalApi.Scouter.ScouterService.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.Scouter.ScouterService",
    protoc_gen_elixir_version: "0.17.1"

  rpc(:Signal, InternalApi.Scouter.SignalRequest, InternalApi.Scouter.SignalResponse)

  rpc(:ListEvents, InternalApi.Scouter.ListEventsRequest, InternalApi.Scouter.ListEventsResponse)
end

defmodule InternalApi.Scouter.ScouterService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Scouter.ScouterService.Service
end
