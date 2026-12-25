# Used by "mix format"
[
  import_deps: [:ecto, :grpc_server, :protobuf],
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"],
  subdirectories: ["priv/*/migrations"]
]
