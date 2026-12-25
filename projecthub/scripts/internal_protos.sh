#!/usr/bin/env sh

list='include/internal_api/response_status
projecthub
user
organization
cache
include/internal_api/status
periodic_scheduler
artifacthub
repository
repository_integrator
feature
health
rbac
'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source -I /home/protoc/source/include --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/$element.proto

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p "$(dirname /home/protoc/code/lib/internal_api/$element)"
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/internal_api/$element.pb.ex \;
done
