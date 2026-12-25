defmodule InternalApi.Billing.CanSetupOrganizationRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Billing.CanSetupOrganizationRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:owner_id, 1, type: :string, json_name: "ownerId")
  field(:reserve, 2, type: :bool)
end

defmodule InternalApi.Billing.CanSetupOrganizationResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Billing.CanSetupOrganizationResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:allowed, 1, type: :bool)
  field(:errors, 2, repeated: true, type: :string)
end

defmodule InternalApi.Billing.BillingService.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.Billing.BillingService",
    protoc_gen_elixir_version: "0.17.1"

  rpc(
    :CanSetupOrganization,
    InternalApi.Billing.CanSetupOrganizationRequest,
    InternalApi.Billing.CanSetupOrganizationResponse
  )
end

defmodule InternalApi.Billing.BillingService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Billing.BillingService.Service
end
