defmodule InternalApi.Notifications.Notification.Rule.Filter.State do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Notifications.Notification.Rule.Filter.State",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:STARTED, 0)
  field(:FINISHED, 1)
end

defmodule InternalApi.Notifications.Notification.Rule.Filter.Results do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Notifications.Notification.Rule.Filter.Results",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:PASSED, 0)
  field(:STOPPED, 1)
  field(:CANCELED, 2)
  field(:FAILED, 3)
end

defmodule InternalApi.Notifications.Notification.Rule.Notify.Status do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Notifications.Notification.Rule.Notify.Status",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:ACTIVE, 0)
  field(:INACTIVE, 1)
end

defmodule InternalApi.Notifications.ListRequest.Order do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Notifications.ListRequest.Order",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:BY_NAME_ASC, 0)
end

defmodule InternalApi.Notifications.RequestMeta do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.RequestMeta",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:user_id, 2, type: :string, json_name: "userId")
end

defmodule InternalApi.Notifications.Notification.Rule.Filter do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Rule.Filter",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:projects, 1, repeated: true, type: :string)
  field(:branches, 2, repeated: true, type: :string)
  field(:pipelines, 3, repeated: true, type: :string)
  field(:blocks, 4, repeated: true, type: :string)

  field(:states, 5,
    repeated: true,
    type: InternalApi.Notifications.Notification.Rule.Filter.State,
    enum: true
  )

  field(:results, 6,
    repeated: true,
    type: InternalApi.Notifications.Notification.Rule.Filter.Results,
    enum: true
  )

  field(:tags, 7, repeated: true, type: :string)
end

defmodule InternalApi.Notifications.Notification.Rule.Notify.Slack do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Rule.Notify.Slack",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:endpoint, 1, type: :string)
  field(:channels, 2, repeated: true, type: :string)
  field(:message, 3, type: :string)
  field(:status, 4, type: InternalApi.Notifications.Notification.Rule.Notify.Status, enum: true)
end

defmodule InternalApi.Notifications.Notification.Rule.Notify.Email do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Rule.Notify.Email",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:subject, 1, type: :string)
  field(:cc, 2, repeated: true, type: :string)
  field(:bcc, 3, repeated: true, type: :string)
  field(:content, 4, type: :string)
  field(:status, 5, type: InternalApi.Notifications.Notification.Rule.Notify.Status, enum: true)
end

defmodule InternalApi.Notifications.Notification.Rule.Notify.Webhook do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Rule.Notify.Webhook",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:endpoint, 1, type: :string)
  field(:timeout, 2, type: :int32)
  field(:action, 3, type: :string)
  field(:retries, 4, type: :int32)
  field(:status, 5, type: InternalApi.Notifications.Notification.Rule.Notify.Status, enum: true)
  field(:secret, 6, type: :string)
end

defmodule InternalApi.Notifications.Notification.Rule.Notify do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Rule.Notify",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:slack, 1, type: InternalApi.Notifications.Notification.Rule.Notify.Slack)
  field(:email, 2, type: InternalApi.Notifications.Notification.Rule.Notify.Email)
  field(:webhook, 3, type: InternalApi.Notifications.Notification.Rule.Notify.Webhook)
end

defmodule InternalApi.Notifications.Notification.Rule do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Rule",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :string)
  field(:filter, 2, type: InternalApi.Notifications.Notification.Rule.Filter)
  field(:notify, 3, type: InternalApi.Notifications.Notification.Rule.Notify)
end

defmodule InternalApi.Notifications.Notification.Status.Failure do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Status.Failure",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:time, 1, type: :int64)
  field(:message, 2, type: :string)
end

defmodule InternalApi.Notifications.Notification.Status do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification.Status",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:failures, 1, repeated: true, type: InternalApi.Notifications.Notification.Status.Failure)
end

defmodule InternalApi.Notifications.Notification do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.Notification",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:name, 1, type: :string)
  field(:id, 2, type: :string)
  field(:create_time, 3, type: Google.Protobuf.Timestamp, json_name: "createTime")
  field(:update_time, 4, type: Google.Protobuf.Timestamp, json_name: "updateTime")
  field(:rules, 5, repeated: true, type: InternalApi.Notifications.Notification.Rule)
  field(:status, 6, type: InternalApi.Notifications.Notification.Status)
  field(:org_id, 7, type: :string, json_name: "orgId")
  field(:creator_id, 8, type: :string, json_name: "creatorId")
end

defmodule InternalApi.Notifications.ListRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.ListRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:metadata, 1, type: InternalApi.Notifications.RequestMeta)
  field(:page_size, 2, type: :int32, json_name: "pageSize")
  field(:page_token, 3, type: :string, json_name: "pageToken")
  field(:order, 4, type: InternalApi.Notifications.ListRequest.Order, enum: true)
end

defmodule InternalApi.Notifications.ListResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.ListResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:notifications, 1, repeated: true, type: InternalApi.Notifications.Notification)
  field(:next_page_token, 2, type: :string, json_name: "nextPageToken")
end

defmodule InternalApi.Notifications.DescribeRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.DescribeRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:metadata, 1, type: InternalApi.Notifications.RequestMeta)
  field(:id, 2, type: :string)
  field(:name, 3, type: :string)
end

defmodule InternalApi.Notifications.DescribeResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.DescribeResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:notification, 1, type: InternalApi.Notifications.Notification)
end

defmodule InternalApi.Notifications.CreateRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.CreateRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:metadata, 1, type: InternalApi.Notifications.RequestMeta)
  field(:notification, 2, type: InternalApi.Notifications.Notification)
end

defmodule InternalApi.Notifications.CreateResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.CreateResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:notification, 1, type: InternalApi.Notifications.Notification)
end

defmodule InternalApi.Notifications.UpdateRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.UpdateRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:metadata, 1, type: InternalApi.Notifications.RequestMeta)
  field(:id, 2, type: :string)
  field(:name, 3, type: :string)
  field(:notification, 4, type: InternalApi.Notifications.Notification)
end

defmodule InternalApi.Notifications.UpdateResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.UpdateResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:notification, 1, type: InternalApi.Notifications.Notification)
end

defmodule InternalApi.Notifications.DestroyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.DestroyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:metadata, 1, type: InternalApi.Notifications.RequestMeta)
  field(:id, 2, type: :string)
  field(:name, 3, type: :string)
end

defmodule InternalApi.Notifications.DestroyResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Notifications.DestroyResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:id, 1, type: :string)
end

defmodule InternalApi.Notifications.NotificationsApi.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.Notifications.NotificationsApi",
    protoc_gen_elixir_version: "0.17.1"

  rpc(:List, InternalApi.Notifications.ListRequest, InternalApi.Notifications.ListResponse)

  rpc(
    :Describe,
    InternalApi.Notifications.DescribeRequest,
    InternalApi.Notifications.DescribeResponse
  )

  rpc(:Create, InternalApi.Notifications.CreateRequest, InternalApi.Notifications.CreateResponse)

  rpc(:Update, InternalApi.Notifications.UpdateRequest, InternalApi.Notifications.UpdateResponse)

  rpc(
    :Destroy,
    InternalApi.Notifications.DestroyRequest,
    InternalApi.Notifications.DestroyResponse
  )
end

defmodule InternalApi.Notifications.NotificationsApi.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Notifications.NotificationsApi.Service
end
