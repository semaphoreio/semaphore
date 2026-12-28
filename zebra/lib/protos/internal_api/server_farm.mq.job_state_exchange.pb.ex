defmodule InternalApi.ServerFarm.MQ.JobStateExchange.JobStarted do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.ServerFarm.MQ.JobStateExchange.JobStarted",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :job_id, 1, type: :bytes, json_name: "jobId"
  field :timestamp, 2, type: Google.Protobuf.Timestamp
  field :agent_id, 3, type: :bytes, json_name: "agentId"
  field :agent_name, 4, type: :bytes, json_name: "agentName"
end

defmodule InternalApi.ServerFarm.MQ.JobStateExchange.JobFinished do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.ServerFarm.MQ.JobStateExchange.JobFinished",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field :job_id, 1, type: :bytes, json_name: "jobId"
  field :timestamp, 2, type: Google.Protobuf.Timestamp
  field :self_hosted, 3, type: :bool, json_name: "selfHosted"
end
