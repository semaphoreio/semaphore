defmodule InternalApi.Repository.Collaborator.Permission do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Repository.Collaborator.Permission",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:ADMIN, 0)
  field(:WRITE, 1)
  field(:READ, 2)
end

defmodule InternalApi.Repository.CreateBuildStatusRequest.Status do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Repository.CreateBuildStatusRequest.Status",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:SUCCESS, 0)
  field(:PENDING, 1)
  field(:FAILURE, 2)
  field(:STOPPED, 3)
end

defmodule InternalApi.Repository.CreateBuildStatusResponse.Code do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Repository.CreateBuildStatusResponse.Code",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:CUSTOM, 0)
  field(:OK, 1)
  field(:VALIDATION_FAILED, 2)
  field(:SERVICE_ERROR, 3)
  field(:UNAUTHORIZED, 4)
  field(:ACCOUNT_SUSPENDED, 5)
end

defmodule InternalApi.Repository.GetChangedFilePathsRequest.ComparisonType do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Repository.GetChangedFilePathsRequest.ComparisonType",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:HEAD_TO_MERGE_BASE, 0)
  field(:HEAD_TO_HEAD, 1)
end

defmodule InternalApi.Repository.CommitRequest.Change.Action do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Repository.CommitRequest.Change.Action",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:ADD_FILE, 0)
  field(:MODIFY_FILE, 1)
  field(:DELETE_FILE, 2)
end

defmodule InternalApi.Repository.DescribeRevisionRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeRevisionRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:revision, 2, type: InternalApi.Repository.Revision)
end

defmodule InternalApi.Repository.DescribeRevisionResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeRevisionResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:commit, 1, type: InternalApi.Repository.Commit)
end

defmodule InternalApi.Repository.Commit do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.Commit",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:sha, 1, type: :bytes)
  field(:msg, 2, type: :bytes)
  field(:author_name, 3, type: :bytes, json_name: "authorName")
  field(:author_uuid, 4, type: :bytes, json_name: "authorUuid")
  field(:author_avatar_url, 5, type: :bytes, json_name: "authorAvatarUrl")
end

defmodule InternalApi.Repository.DeployKey do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DeployKey",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:title, 1, type: :bytes)
  field(:fingerprint, 2, type: :bytes)
  field(:created_at, 3, type: Google.Protobuf.Timestamp, json_name: "createdAt")
  field(:public_key, 4, type: :bytes, json_name: "publicKey")
end

defmodule InternalApi.Repository.DescribeRemoteRepositoryRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeRemoteRepositoryRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:user_id, 1, type: :bytes, json_name: "userId")

  field(:integration_type, 2,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    json_name: "integrationType",
    enum: true
  )

  field(:url, 3, type: :bytes)
end

defmodule InternalApi.Repository.DescribeRemoteRepositoryResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeRemoteRepositoryResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:remote_repository, 1,
    type: InternalApi.Repository.RemoteRepository,
    json_name: "remoteRepository"
  )
end

defmodule InternalApi.Repository.CheckDeployKeyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CheckDeployKeyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.CheckDeployKeyResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CheckDeployKeyResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:deploy_key, 1, type: InternalApi.Repository.DeployKey, json_name: "deployKey")
end

defmodule InternalApi.Repository.RegenerateDeployKeyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RegenerateDeployKeyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.RegenerateDeployKeyResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RegenerateDeployKeyResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:deploy_key, 1, type: InternalApi.Repository.DeployKey, json_name: "deployKey")
end

defmodule InternalApi.Repository.Webhook do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.Webhook",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:url, 1, type: :bytes)
end

defmodule InternalApi.Repository.CheckWebhookRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CheckWebhookRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.CheckWebhookResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CheckWebhookResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:webhook, 1, type: InternalApi.Repository.Webhook)
end

defmodule InternalApi.Repository.RegenerateWebhookRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RegenerateWebhookRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.RegenerateWebhookResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RegenerateWebhookResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:webhook, 1, type: InternalApi.Repository.Webhook)
end

defmodule InternalApi.Repository.ForkRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ForkRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:user_id, 1, type: :bytes, json_name: "userId")

  field(:integration_type, 2,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    json_name: "integrationType",
    enum: true
  )

  field(:url, 3, type: :bytes)
end

defmodule InternalApi.Repository.ForkResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ForkResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:remote_repository, 1,
    type: InternalApi.Repository.RemoteRepository,
    json_name: "remoteRepository"
  )
end

defmodule InternalApi.Repository.ListAccessibleRepositoriesRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ListAccessibleRepositoriesRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:user_id, 1, type: :bytes, json_name: "userId")

  field(:integration_type, 2,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    json_name: "integrationType",
    enum: true
  )

  field(:page_token, 3, type: :bytes, json_name: "pageToken")
  field(:only_public, 4, type: :bool, json_name: "onlyPublic")
end

defmodule InternalApi.Repository.ListAccessibleRepositoriesResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ListAccessibleRepositoriesResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repositories, 1, repeated: true, type: InternalApi.Repository.RemoteRepository)
  field(:next_page_token, 2, type: :bytes, json_name: "nextPageToken")
end

defmodule InternalApi.Repository.ListCollaboratorsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ListCollaboratorsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:page_token, 2, type: :bytes, json_name: "pageToken")
end

defmodule InternalApi.Repository.ListCollaboratorsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ListCollaboratorsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:collaborators, 1, repeated: true, type: InternalApi.Repository.Collaborator)
  field(:next_page_token, 2, type: :bytes, json_name: "nextPageToken")
end

defmodule InternalApi.Repository.Collaborator do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.Collaborator",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:id, 1, type: :bytes)
  field(:login, 2, type: :bytes)
  field(:permission, 3, type: InternalApi.Repository.Collaborator.Permission, enum: true)
end

defmodule InternalApi.Repository.CreateBuildStatusRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CreateBuildStatusRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:commit_sha, 2, type: :bytes, json_name: "commitSha")
  field(:status, 3, type: InternalApi.Repository.CreateBuildStatusRequest.Status, enum: true)
  field(:url, 4, type: :bytes)
  field(:description, 5, type: :bytes)
  field(:context, 6, type: :bytes)
  field(:source_id, 7, type: :bytes, json_name: "sourceId")
end

defmodule InternalApi.Repository.CreateBuildStatusResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CreateBuildStatusResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:code, 1, type: InternalApi.Repository.CreateBuildStatusResponse.Code, enum: true)
  field(:skipped, 2, type: :bool)
end

defmodule InternalApi.Repository.DescribeRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:include_private_ssh_key, 2, type: :bool, json_name: "includePrivateSshKey")
end

defmodule InternalApi.Repository.DescribeResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository, 1, type: InternalApi.Repository.Repository)
  field(:private_ssh_key, 2, type: :bytes, json_name: "privateSshKey")
end

defmodule InternalApi.Repository.DescribeManyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeManyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_ids, 1, repeated: true, type: :bytes, json_name: "repositoryIds")
  field(:project_ids, 2, repeated: true, type: :bytes, json_name: "projectIds")
end

defmodule InternalApi.Repository.DescribeManyResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DescribeManyResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repositories, 1, repeated: true, type: InternalApi.Repository.Repository)
end

defmodule InternalApi.Repository.ListRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ListRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:project_id, 1, type: :bytes, json_name: "projectId")
end

defmodule InternalApi.Repository.ListResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ListResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repositories, 1, repeated: true, type: InternalApi.Repository.Repository)
end

defmodule InternalApi.Repository.Repository do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.Repository",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:id, 1, type: :bytes)
  field(:name, 2, type: :bytes)
  field(:owner, 3, type: :bytes)
  field(:private, 4, type: :bool)
  field(:provider, 5, type: :bytes)
  field(:url, 6, type: :bytes)
  field(:project_id, 7, type: :bytes, json_name: "projectId")
  field(:pipeline_file, 8, type: :bytes, json_name: "pipelineFile")

  field(:integration_type, 9,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    json_name: "integrationType",
    enum: true
  )

  field(:commit_status, 10,
    type: InternalApi.Projecthub.Project.Spec.Repository.Status,
    json_name: "commitStatus"
  )

  field(:whitelist, 11, type: InternalApi.Projecthub.Project.Spec.Repository.Whitelist)
  field(:hook_id, 12, type: :bytes, json_name: "hookId")
  field(:default_branch, 13, type: :bytes, json_name: "defaultBranch")
  field(:connected, 14, type: :bool)
end

defmodule InternalApi.Repository.RemoteRepository do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RemoteRepository",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:id, 1, type: :bytes)
  field(:name, 2, type: :bytes)
  field(:description, 3, type: :bytes)
  field(:url, 4, type: :bytes)
  field(:full_name, 5, type: :bytes, json_name: "fullName")
  field(:addable, 6, type: :bool)
  field(:reason, 7, type: :bytes)
end

defmodule InternalApi.Repository.Revision do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.Revision",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:commit_sha, 1, type: :bytes, json_name: "commitSha")
  field(:reference, 2, type: :bytes)
end

defmodule InternalApi.Repository.GetFileRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetFileRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:commit_sha, 2, type: :bytes, json_name: "commitSha")
  field(:path, 3, type: :bytes)
end

defmodule InternalApi.Repository.GetFileResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetFileResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:file, 1, type: InternalApi.Repository.File)
end

defmodule InternalApi.Repository.GetFilesRequest.Selector do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetFilesRequest.Selector",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:glob, 1, type: :bytes)
  field(:content_regex, 2, type: :bytes, json_name: "contentRegex")
end

defmodule InternalApi.Repository.GetFilesRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetFilesRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:revision, 2, type: InternalApi.Repository.Revision)
  field(:selectors, 3, repeated: true, type: InternalApi.Repository.GetFilesRequest.Selector)
  field(:include_content, 4, type: :bool, json_name: "includeContent")
end

defmodule InternalApi.Repository.GetFilesResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetFilesResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:files, 1, repeated: true, type: InternalApi.Repository.File)
end

defmodule InternalApi.Repository.File do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.File",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:path, 1, type: :bytes)
  field(:content, 2, type: :bytes)
end

defmodule InternalApi.Repository.GetChangedFilePathsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetChangedFilePathsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:head_rev, 1, type: InternalApi.Repository.Revision, json_name: "headRev")
  field(:base_rev, 2, type: InternalApi.Repository.Revision, json_name: "baseRev")
  field(:repository_id, 3, type: :bytes, json_name: "repositoryId")

  field(:comparison_type, 4,
    type: InternalApi.Repository.GetChangedFilePathsRequest.ComparisonType,
    json_name: "comparisonType",
    enum: true
  )
end

defmodule InternalApi.Repository.GetChangedFilePathsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetChangedFilePathsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:changed_file_paths, 1, repeated: true, type: :bytes, json_name: "changedFilePaths")
end

defmodule InternalApi.Repository.GetSshKeyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetSshKeyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.GetSshKeyResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.GetSshKeyResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:private_ssh_key, 1, type: :bytes, json_name: "privateSshKey")
end

defmodule InternalApi.Repository.CommitRequest.Change do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CommitRequest.Change",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:action, 1, type: InternalApi.Repository.CommitRequest.Change.Action, enum: true)
  field(:file, 2, type: InternalApi.Repository.File)
end

defmodule InternalApi.Repository.CommitRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CommitRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:user_id, 2, type: :bytes, json_name: "userId")
  field(:branch_name, 3, type: :bytes, json_name: "branchName")
  field(:commit_message, 4, type: :bytes, json_name: "commitMessage")
  field(:changes, 5, repeated: true, type: InternalApi.Repository.CommitRequest.Change)
end

defmodule InternalApi.Repository.CommitResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CommitResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:revision, 1, type: InternalApi.Repository.Revision)
end

defmodule InternalApi.Repository.CreateRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CreateRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:project_id, 1, type: :bytes, json_name: "projectId")
  field(:user_id, 2, type: :bytes, json_name: "userId")
  field(:pipeline_file, 3, type: :bytes, json_name: "pipelineFile")
  field(:repository_url, 4, type: :bytes, json_name: "repositoryUrl")
  field(:request_id, 5, type: :bytes, json_name: "requestId")
  field(:only_public, 6, type: :bool, json_name: "onlyPublic")

  field(:integration_type, 7,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    json_name: "integrationType",
    enum: true
  )

  field(:commit_status, 8,
    type: InternalApi.Projecthub.Project.Spec.Repository.Status,
    json_name: "commitStatus"
  )

  field(:whitelist, 9, type: InternalApi.Projecthub.Project.Spec.Repository.Whitelist)
  field(:default_branch, 10, type: :bytes, json_name: "defaultBranch")
end

defmodule InternalApi.Repository.CreateResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.CreateResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository, 1, type: InternalApi.Repository.Repository)
end

defmodule InternalApi.Repository.DeleteRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DeleteRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.DeleteResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.DeleteResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository, 1, type: InternalApi.Repository.Repository)
end

defmodule InternalApi.Repository.UpdateRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.UpdateRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
  field(:url, 2, type: :bytes)
  field(:pipeline_file, 3, type: :bytes, json_name: "pipelineFile")

  field(:integration_type, 4,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    json_name: "integrationType",
    enum: true
  )

  field(:commit_status, 5,
    type: InternalApi.Projecthub.Project.Spec.Repository.Status,
    json_name: "commitStatus"
  )

  field(:whitelist, 6, type: InternalApi.Projecthub.Project.Spec.Repository.Whitelist)
  field(:default_branch, 7, type: :bytes, json_name: "defaultBranch")
end

defmodule InternalApi.Repository.UpdateResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.UpdateResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository, 1, type: InternalApi.Repository.Repository)
end

defmodule InternalApi.Repository.RemoteRepositoryChanged do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RemoteRepositoryChanged",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:remote_id, 1, type: :bytes, json_name: "remoteId")
  field(:repository_id, 2, type: :bytes, json_name: "repositoryId")
  field(:timestamp, 3, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Repository.VerifyWebhookSignatureRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.VerifyWebhookSignatureRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:organization_id, 1, type: :bytes, json_name: "organizationId")
  field(:repository_id, 2, type: :bytes, json_name: "repositoryId")
  field(:payload, 3, type: :bytes)
  field(:signature, 4, type: :bytes)
end

defmodule InternalApi.Repository.VerifyWebhookSignatureResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.VerifyWebhookSignatureResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:valid, 1, type: :bool)
end

defmodule InternalApi.Repository.ClearExternalDataRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ClearExternalDataRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.ClearExternalDataResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.ClearExternalDataResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository, 1, type: InternalApi.Repository.Repository)
end

defmodule InternalApi.Repository.RegenerateWebhookSecretRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RegenerateWebhookSecretRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:repository_id, 1, type: :bytes, json_name: "repositoryId")
end

defmodule InternalApi.Repository.RegenerateWebhookSecretResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Repository.RegenerateWebhookSecretResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:secret, 1, type: :bytes)
end

defmodule InternalApi.Repository.RepositoryService.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.Repository.RepositoryService",
    protoc_gen_elixir_version: "0.17.1"

  rpc(:Describe, InternalApi.Repository.DescribeRequest, InternalApi.Repository.DescribeResponse)

  rpc(
    :DescribeMany,
    InternalApi.Repository.DescribeManyRequest,
    InternalApi.Repository.DescribeManyResponse
  )

  rpc(:List, InternalApi.Repository.ListRequest, InternalApi.Repository.ListResponse)

  rpc(:Create, InternalApi.Repository.CreateRequest, InternalApi.Repository.CreateResponse)

  rpc(:Update, InternalApi.Repository.UpdateRequest, InternalApi.Repository.UpdateResponse)

  rpc(:Delete, InternalApi.Repository.DeleteRequest, InternalApi.Repository.DeleteResponse)

  rpc(:GetFile, InternalApi.Repository.GetFileRequest, InternalApi.Repository.GetFileResponse)

  rpc(:GetFiles, InternalApi.Repository.GetFilesRequest, InternalApi.Repository.GetFilesResponse)

  rpc(
    :GetChangedFilePaths,
    InternalApi.Repository.GetChangedFilePathsRequest,
    InternalApi.Repository.GetChangedFilePathsResponse
  )

  rpc(:Commit, InternalApi.Repository.CommitRequest, InternalApi.Repository.CommitResponse)

  rpc(
    :GetSshKey,
    InternalApi.Repository.GetSshKeyRequest,
    InternalApi.Repository.GetSshKeyResponse
  )

  rpc(
    :ListAccessibleRepositories,
    InternalApi.Repository.ListAccessibleRepositoriesRequest,
    InternalApi.Repository.ListAccessibleRepositoriesResponse
  )

  rpc(
    :ListCollaborators,
    InternalApi.Repository.ListCollaboratorsRequest,
    InternalApi.Repository.ListCollaboratorsResponse
  )

  rpc(
    :CreateBuildStatus,
    InternalApi.Repository.CreateBuildStatusRequest,
    InternalApi.Repository.CreateBuildStatusResponse
  )

  rpc(
    :CheckDeployKey,
    InternalApi.Repository.CheckDeployKeyRequest,
    InternalApi.Repository.CheckDeployKeyResponse
  )

  rpc(
    :RegenerateDeployKey,
    InternalApi.Repository.RegenerateDeployKeyRequest,
    InternalApi.Repository.RegenerateDeployKeyResponse
  )

  rpc(
    :CheckWebhook,
    InternalApi.Repository.CheckWebhookRequest,
    InternalApi.Repository.CheckWebhookResponse
  )

  rpc(
    :RegenerateWebhook,
    InternalApi.Repository.RegenerateWebhookRequest,
    InternalApi.Repository.RegenerateWebhookResponse
  )

  rpc(:Fork, InternalApi.Repository.ForkRequest, InternalApi.Repository.ForkResponse)

  rpc(
    :DescribeRemoteRepository,
    InternalApi.Repository.DescribeRemoteRepositoryRequest,
    InternalApi.Repository.DescribeRemoteRepositoryResponse
  )

  rpc(
    :DescribeRevision,
    InternalApi.Repository.DescribeRevisionRequest,
    InternalApi.Repository.DescribeRevisionResponse
  )

  rpc(
    :VerifyWebhookSignature,
    InternalApi.Repository.VerifyWebhookSignatureRequest,
    InternalApi.Repository.VerifyWebhookSignatureResponse
  )

  rpc(
    :ClearExternalData,
    InternalApi.Repository.ClearExternalDataRequest,
    InternalApi.Repository.ClearExternalDataResponse
  )

  rpc(
    :RegenerateWebhookSecret,
    InternalApi.Repository.RegenerateWebhookSecretRequest,
    InternalApi.Repository.RegenerateWebhookSecretResponse
  )
end

defmodule InternalApi.Repository.RepositoryService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Repository.RepositoryService.Service
end
