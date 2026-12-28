defmodule InternalApi.Chmura.OccupyAgentRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Chmura.OccupyAgentRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :request_id, 1, type: :bytes, json_name: "requestId"
  field :machine, 2, type: InternalApi.Chmura.Agent.Machine
end

defmodule InternalApi.Chmura.OccupyAgentResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Chmura.OccupyAgentResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :agent, 2, type: InternalApi.Chmura.Agent
end

defmodule InternalApi.Chmura.Agent.Machine do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Chmura.Agent.Machine",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :type, 1, type: :bytes
  field :os_image, 2, type: :bytes, json_name: "osImage"
end

defmodule InternalApi.Chmura.Agent do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Chmura.Agent",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :id, 1, type: :bytes
  field :machine, 2, type: InternalApi.Chmura.Agent.Machine
  field :ip_address, 3, type: :bytes, json_name: "ipAddress"
  field :ctrl_port, 4, type: :int32, json_name: "ctrlPort"
  field :ssh_port, 5, type: :int32, json_name: "sshPort"
  field :auth_token, 6, type: :bytes, json_name: "authToken"
end

defmodule InternalApi.Chmura.ReleaseAgentRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Chmura.ReleaseAgentRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :agent_id, 1, type: :bytes, json_name: "agentId"
end

defmodule InternalApi.Chmura.ReleaseAgentResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Chmura.ReleaseAgentResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3
end

defmodule InternalApi.Chmura.Chmura.Service do
  @moduledoc false

  use GRPC.Service, name: "InternalApi.Chmura.Chmura", protoc_gen_elixir_version: "0.17.1"

  rpc :OccupyAgent, InternalApi.Chmura.OccupyAgentRequest, InternalApi.Chmura.OccupyAgentResponse

  rpc :ReleaseAgent,
      InternalApi.Chmura.ReleaseAgentRequest,
      InternalApi.Chmura.ReleaseAgentResponse
end

defmodule InternalApi.Chmura.Chmura.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Chmura.Chmura.Service
end
