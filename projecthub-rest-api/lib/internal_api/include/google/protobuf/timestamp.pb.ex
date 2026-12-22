defmodule Google.Protobuf.Timestamp do
  @moduledoc false

  use Protobuf,
    full_name: "google.protobuf.Timestamp",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:seconds, 1, type: :int64)
  field(:nanos, 2, type: :int32)
end
