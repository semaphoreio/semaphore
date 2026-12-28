defmodule InternalApi.License.VerifyLicenseRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.License.VerifyLicenseRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3
end

defmodule InternalApi.License.VerifyLicenseResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.License.VerifyLicenseResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:valid, 1, type: :bool)
  field(:expires_at, 2, type: Google.Protobuf.Timestamp, json_name: "expiresAt")
  field(:max_users, 3, type: :int32, json_name: "maxUsers")
  field(:enabled_features, 4, repeated: true, type: :bytes, json_name: "enabledFeatures")
  field(:message, 5, type: :bytes)
end

defmodule InternalApi.License.LicenseService.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.License.LicenseService",
    protoc_gen_elixir_version: "0.17.1"

  rpc(
    :VerifyLicense,
    InternalApi.License.VerifyLicenseRequest,
    InternalApi.License.VerifyLicenseResponse
  )
end

defmodule InternalApi.License.LicenseService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.License.LicenseService.Service
end
