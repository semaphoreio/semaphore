defmodule Semaphore.Jobs.V1alpha.Job.Status.Result do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.jobs.v1alpha.Job.Status.Result",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:NONE, 0)
  field(:PASSED, 1)
  field(:FAILED, 2)
  field(:STOPPED, 3)
end

defmodule Semaphore.Jobs.V1alpha.Job.Status.State do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.jobs.v1alpha.Job.Status.State",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:PENDING, 0)
  field(:QUEUED, 1)
  field(:RUNNING, 2)
  field(:FINISHED, 3)
end

defmodule Semaphore.Jobs.V1alpha.ListJobsRequest.Order do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "semaphore.jobs.v1alpha.ListJobsRequest.Order",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:BY_CREATE_TIME_DESC, 0)
end

defmodule Semaphore.Jobs.V1alpha.Job.Metadata do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Metadata",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
  field(:id, 2, type: :bytes)
  field(:create_time, 3, type: :int64, json_name: "createTime")
  field(:update_time, 4, type: :int64, json_name: "updateTime")
  field(:start_time, 5, type: :int64, json_name: "startTime")
  field(:finish_time, 6, type: :int64, json_name: "finishTime")
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec.Agent.Machine do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec.Agent.Machine",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:type, 1, type: :bytes)
  field(:os_image, 2, type: :bytes, json_name: "osImage")
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec.Agent.Container do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec.Agent.Container",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
  field(:image, 2, type: :bytes)
  field(:command, 3, type: :bytes)

  field(:env_vars, 4,
    repeated: true,
    type: Semaphore.Jobs.V1alpha.Job.Spec.EnvVar,
    json_name: "envVars"
  )

  field(:secrets, 5, repeated: true, type: Semaphore.Jobs.V1alpha.Job.Spec.Secret)
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec.Agent.ImagePullSecret do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec.Agent.ImagePullSecret",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec.Agent do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec.Agent",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:machine, 1, type: Semaphore.Jobs.V1alpha.Job.Spec.Agent.Machine)
  field(:containers, 2, repeated: true, type: Semaphore.Jobs.V1alpha.Job.Spec.Agent.Container)

  field(:image_pull_secrets, 3,
    repeated: true,
    type: Semaphore.Jobs.V1alpha.Job.Spec.Agent.ImagePullSecret,
    json_name: "imagePullSecrets"
  )
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec.Secret do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec.Secret",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec.EnvVar do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec.EnvVar",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
  field(:value, 2, type: :bytes)
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec.File do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec.File",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:path, 1, type: :bytes)
  field(:content, 2, type: :bytes)
end

defmodule Semaphore.Jobs.V1alpha.Job.Spec do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Spec",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:project_id, 1, type: :bytes, json_name: "projectId")
  field(:agent, 2, type: Semaphore.Jobs.V1alpha.Job.Spec.Agent)
  field(:secrets, 3, repeated: true, type: Semaphore.Jobs.V1alpha.Job.Spec.Secret)

  field(:env_vars, 4,
    repeated: true,
    type: Semaphore.Jobs.V1alpha.Job.Spec.EnvVar,
    json_name: "envVars"
  )

  field(:files, 5, repeated: true, type: Semaphore.Jobs.V1alpha.Job.Spec.File)
  field(:commands, 6, repeated: true, type: :bytes)
  field(:epilogue_commands, 7, repeated: true, type: :bytes, json_name: "epilogueCommands")

  field(:epilogue_always_commands, 8,
    repeated: true,
    type: :bytes,
    json_name: "epilogueAlwaysCommands"
  )

  field(:epilogue_on_pass_commands, 9,
    repeated: true,
    type: :bytes,
    json_name: "epilogueOnPassCommands"
  )

  field(:epilogue_on_fail_commands, 10,
    repeated: true,
    type: :bytes,
    json_name: "epilogueOnFailCommands"
  )
end

defmodule Semaphore.Jobs.V1alpha.Job.Status.Agent.Port do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Status.Agent.Port",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :bytes)
  field(:number, 2, type: :int32)
end

defmodule Semaphore.Jobs.V1alpha.Job.Status.Agent do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Status.Agent",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:ip, 1, type: :bytes)
  field(:ports, 2, repeated: true, type: Semaphore.Jobs.V1alpha.Job.Status.Agent.Port)
  field(:name, 3, type: :bytes)
end

defmodule Semaphore.Jobs.V1alpha.Job.Status do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job.Status",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:result, 1, type: Semaphore.Jobs.V1alpha.Job.Status.Result, enum: true)
  field(:state, 2, type: Semaphore.Jobs.V1alpha.Job.Status.State, enum: true)
  field(:agent, 3, type: Semaphore.Jobs.V1alpha.Job.Status.Agent)
end

defmodule Semaphore.Jobs.V1alpha.Job do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Job",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:metadata, 1, type: Semaphore.Jobs.V1alpha.Job.Metadata)
  field(:spec, 2, type: Semaphore.Jobs.V1alpha.Job.Spec)
  field(:status, 3, type: Semaphore.Jobs.V1alpha.Job.Status)
end

defmodule Semaphore.Jobs.V1alpha.ListJobsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.ListJobsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:page_size, 1, type: :int32, json_name: "pageSize")
  field(:page_token, 2, type: :bytes, json_name: "pageToken")
  field(:order, 3, type: Semaphore.Jobs.V1alpha.ListJobsRequest.Order, enum: true)
  field(:states, 4, repeated: true, type: Semaphore.Jobs.V1alpha.Job.Status.State, enum: true)
end

defmodule Semaphore.Jobs.V1alpha.ListJobsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.ListJobsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:jobs, 1, repeated: true, type: Semaphore.Jobs.V1alpha.Job)
  field(:next_page_token, 2, type: :bytes, json_name: "nextPageToken")
end

defmodule Semaphore.Jobs.V1alpha.GetJobRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.GetJobRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:job_id, 1, type: :bytes, json_name: "jobId")
end

defmodule Semaphore.Jobs.V1alpha.StopJobRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.StopJobRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:job_id, 1, type: :bytes, json_name: "jobId")
end

defmodule Semaphore.Jobs.V1alpha.Empty do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.Empty",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3
end

defmodule Semaphore.Jobs.V1alpha.GetJobDebugSSHKeyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.GetJobDebugSSHKeyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:job_id, 1, type: :bytes, json_name: "jobId")
end

defmodule Semaphore.Jobs.V1alpha.JobDebugSSHKey do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.JobDebugSSHKey",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:key, 1, type: :bytes)
end

defmodule Semaphore.Jobs.V1alpha.CreateDebugJobRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.CreateDebugJobRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:job_id, 1, type: :bytes, json_name: "jobId")
  field(:duration, 2, type: :int32)
end

defmodule Semaphore.Jobs.V1alpha.CreateDebugProjectRequest do
  @moduledoc false

  use Protobuf,
    full_name: "semaphore.jobs.v1alpha.CreateDebugProjectRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:project_id_or_name, 1, type: :bytes, json_name: "projectIdOrName")
  field(:duration, 2, type: :int32)
  field(:machine_type, 3, type: :bytes, json_name: "machineType")
end

defmodule Semaphore.Jobs.V1alpha.JobsApi.Service do
  @moduledoc false

  use GRPC.Service, name: "semaphore.jobs.v1alpha.JobsApi", protoc_gen_elixir_version: "0.17.1"

  rpc(:ListJobs, Semaphore.Jobs.V1alpha.ListJobsRequest, Semaphore.Jobs.V1alpha.ListJobsResponse)

  rpc(:GetJob, Semaphore.Jobs.V1alpha.GetJobRequest, Semaphore.Jobs.V1alpha.Job)

  rpc(
    :GetJobDebugSSHKey,
    Semaphore.Jobs.V1alpha.GetJobDebugSSHKeyRequest,
    Semaphore.Jobs.V1alpha.JobDebugSSHKey
  )

  rpc(:CreateJob, Semaphore.Jobs.V1alpha.Job, Semaphore.Jobs.V1alpha.Job)

  rpc(:CreateDebugJob, Semaphore.Jobs.V1alpha.CreateDebugJobRequest, Semaphore.Jobs.V1alpha.Job)

  rpc(
    :CreateDebugProject,
    Semaphore.Jobs.V1alpha.CreateDebugProjectRequest,
    Semaphore.Jobs.V1alpha.Job
  )

  rpc(:StopJob, Semaphore.Jobs.V1alpha.StopJobRequest, Semaphore.Jobs.V1alpha.Empty)
end

defmodule Semaphore.Jobs.V1alpha.JobsApi.Stub do
  @moduledoc false

  use GRPC.Stub, service: Semaphore.Jobs.V1alpha.JobsApi.Service
end
