defmodule InternalApi.Chmura.MQ.AgentUpdated.AgentUpdated do
  @moduledoc false
  use Protobuf, syntax: :proto3

  @type t :: %__MODULE__{
          agent_id: String.t(),
          job_id: String.t(),
          ip_address: String.t(),
          ctrl_port: integer,
          ssh_port: integer,
          at: Google.Protobuf.Timestamp.t(),
          agent_type: String.t(),
          signature: binary
        }
  defstruct [:agent_id, :job_id, :ip_address, :ctrl_port, :ssh_port, :at, :agent_type, :signature]

  field(:agent_id, 1, type: :string)
  field(:job_id, 2, type: :string)
  field(:ip_address, 3, type: :string)
  field(:ctrl_port, 4, type: :int32)
  field(:ssh_port, 5, type: :int32)
  field(:at, 6, type: Google.Protobuf.Timestamp)
  field(:agent_type, 7, type: :string)
  field(:signature, 8, type: :bytes)
end
