defmodule InternalApi.Task.Task.State do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Task.Task.State",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:RUNNING, 0)
  field(:STOPPING, 1)
  field(:FINISHED, 2)
end

defmodule InternalApi.Task.Task.Result do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Task.Task.Result",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:PASSED, 0)
  field(:FAILED, 1)
  field(:STOPPED, 2)
end

defmodule InternalApi.Task.Task.Job.State do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Task.Task.Job.State",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:ENQUEUED, 0)
  field(:RUNNING, 1)
  field(:STOPPING, 2)
  field(:FINISHED, 3)
end

defmodule InternalApi.Task.Task.Job.Result do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Task.Task.Job.Result",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:PASSED, 0)
  field(:FAILED, 1)
  field(:STOPPED, 2)
end

defmodule InternalApi.Task.ScheduleRequest.FailFast do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Task.ScheduleRequest.FailFast",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:NONE, 0)
  field(:STOP, 1)
  field(:CANCEL, 2)
end

defmodule InternalApi.Task.Task.Job do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.Task.Job",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:id, 1, type: :bytes)
  field(:state, 2, type: InternalApi.Task.Task.Job.State, enum: true)
  field(:result, 3, type: InternalApi.Task.Task.Job.Result, enum: true)
  field(:name, 4, type: :bytes)
  field(:index, 5, type: :int32)
  field(:created_at, 7, type: Google.Protobuf.Timestamp, json_name: "createdAt")
  field(:enqueued_at, 8, type: Google.Protobuf.Timestamp, json_name: "enqueuedAt")
  field(:scheduled_at, 9, type: Google.Protobuf.Timestamp, json_name: "scheduledAt")
  field(:started_at, 10, type: Google.Protobuf.Timestamp, json_name: "startedAt")
  field(:finished_at, 11, type: Google.Protobuf.Timestamp, json_name: "finishedAt")
  field(:priority, 12, type: :int32)
  field(:original_job_id, 13, type: :bytes, json_name: "originalJobId")
end

defmodule InternalApi.Task.Task do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.Task",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:id, 1, type: :bytes)
  field(:state, 2, type: InternalApi.Task.Task.State, enum: true)
  field(:result, 3, type: InternalApi.Task.Task.Result, enum: true)
  field(:jobs, 4, repeated: true, type: InternalApi.Task.Task.Job)
  field(:ppl_id, 5, type: :bytes, json_name: "pplId")
  field(:wf_id, 6, type: :bytes, json_name: "wfId")
  field(:hook_id, 10, type: :bytes, json_name: "hookId")
  field(:request_token, 7, type: :bytes, json_name: "requestToken")
  field(:created_at, 8, type: Google.Protobuf.Timestamp, json_name: "createdAt")
  field(:finished_at, 9, type: Google.Protobuf.Timestamp, json_name: "finishedAt")
end

defmodule InternalApi.Task.ScheduleRequest.Job.Agent.Machine do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest.Job.Agent.Machine",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:type, 1, type: :bytes)
  field(:os_image, 2, type: :bytes, json_name: "osImage")
end

defmodule InternalApi.Task.ScheduleRequest.Job.Agent.Container do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest.Job.Agent.Container",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
  field(:image, 2, type: :bytes)
  field(:command, 3, type: :bytes)

  field(:env_vars, 4,
    repeated: true,
    type: InternalApi.Task.ScheduleRequest.Job.EnvVar,
    json_name: "envVars"
  )

  field(:secrets, 5, repeated: true, type: InternalApi.Task.ScheduleRequest.Job.Secret)
  field(:entrypoint, 6, type: :bytes)
  field(:user, 7, type: :bytes)
end

defmodule InternalApi.Task.ScheduleRequest.Job.Agent.ImagePullSecret do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest.Job.Agent.ImagePullSecret",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
end

defmodule InternalApi.Task.ScheduleRequest.Job.Agent do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest.Job.Agent",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:machine, 1, type: InternalApi.Task.ScheduleRequest.Job.Agent.Machine)

  field(:containers, 2,
    repeated: true,
    type: InternalApi.Task.ScheduleRequest.Job.Agent.Container
  )

  field(:image_pull_secrets, 3,
    repeated: true,
    type: InternalApi.Task.ScheduleRequest.Job.Agent.ImagePullSecret,
    json_name: "imagePullSecrets"
  )
end

defmodule InternalApi.Task.ScheduleRequest.Job.EnvVar do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest.Job.EnvVar",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
  field(:value, 2, type: :bytes)
end

defmodule InternalApi.Task.ScheduleRequest.Job.Secret do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest.Job.Secret",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
end

defmodule InternalApi.Task.ScheduleRequest.Job do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest.Job",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
  field(:agent, 2, type: InternalApi.Task.ScheduleRequest.Job.Agent)

  field(:env_vars, 3,
    repeated: true,
    type: InternalApi.Task.ScheduleRequest.Job.EnvVar,
    json_name: "envVars"
  )

  field(:secrets, 4, repeated: true, type: InternalApi.Task.ScheduleRequest.Job.Secret)
  field(:prologue_commands, 5, repeated: true, type: :bytes, json_name: "prologueCommands")
  field(:commands, 6, repeated: true, type: :bytes)
  field(:epilogue_always_cmds, 8, repeated: true, type: :bytes, json_name: "epilogueAlwaysCmds")
  field(:epilogue_on_pass_cmds, 9, repeated: true, type: :bytes, json_name: "epilogueOnPassCmds")
  field(:epilogue_on_fail_cmds, 10, repeated: true, type: :bytes, json_name: "epilogueOnFailCmds")
  field(:execution_time_limit, 11, type: :int32, json_name: "executionTimeLimit")
  field(:priority, 12, type: :int32)
  field(:original_job_id, 13, type: :bytes, json_name: "originalJobId")
end

defmodule InternalApi.Task.ScheduleRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:jobs, 1, repeated: true, type: InternalApi.Task.ScheduleRequest.Job)
  field(:request_token, 2, type: :bytes, json_name: "requestToken")
  field(:ppl_id, 3, type: :bytes, json_name: "pplId")
  field(:wf_id, 4, type: :bytes, json_name: "wfId")
  field(:hook_id, 8, type: :bytes, json_name: "hookId")
  field(:project_id, 5, type: :bytes, json_name: "projectId")
  field(:repository_id, 9, type: :bytes, json_name: "repositoryId")
  field(:deployment_target_id, 10, type: :bytes, json_name: "deploymentTargetId")
  field(:org_id, 6, type: :bytes, json_name: "orgId")

  field(:fail_fast, 7,
    type: InternalApi.Task.ScheduleRequest.FailFast,
    json_name: "failFast",
    enum: true
  )

  field(:original_task_id, 11, type: :bytes, json_name: "originalTaskId")
end

defmodule InternalApi.Task.ScheduleResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.ScheduleResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:task, 1, type: InternalApi.Task.Task)
end

defmodule InternalApi.Task.DescribeRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.DescribeRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:task_id, 1, type: :bytes, json_name: "taskId")
end

defmodule InternalApi.Task.DescribeResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.DescribeResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:task, 1, type: InternalApi.Task.Task)
end

defmodule InternalApi.Task.DescribeManyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.DescribeManyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:task_ids, 1, repeated: true, type: :bytes, json_name: "taskIds")
end

defmodule InternalApi.Task.DescribeManyResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.DescribeManyResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:tasks, 1, repeated: true, type: InternalApi.Task.Task)
end

defmodule InternalApi.Task.TerminateRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.TerminateRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:task_id, 1, type: :bytes, json_name: "taskId")
end

defmodule InternalApi.Task.TerminateResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.TerminateResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:message, 1, type: :bytes)
end

defmodule InternalApi.Task.TaskStarted do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.TaskStarted",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:task_id, 1, type: :bytes, json_name: "taskId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Task.TaskFinished do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Task.TaskFinished",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:task_id, 1, type: :bytes, json_name: "taskId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Task.TaskService.Service do
  @moduledoc false

  use GRPC.Service, name: "InternalApi.Task.TaskService", protoc_gen_elixir_version: "0.17.1"

  rpc(:Schedule, InternalApi.Task.ScheduleRequest, InternalApi.Task.ScheduleResponse)

  rpc(:Describe, InternalApi.Task.DescribeRequest, InternalApi.Task.DescribeResponse)

  rpc(:DescribeMany, InternalApi.Task.DescribeManyRequest, InternalApi.Task.DescribeManyResponse)

  rpc(:Terminate, InternalApi.Task.TerminateRequest, InternalApi.Task.TerminateResponse)
end

defmodule InternalApi.Task.TaskService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Task.TaskService.Service
end
