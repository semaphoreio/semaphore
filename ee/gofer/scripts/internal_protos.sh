#!/usr/bin/env sh
list='include/internal_api/response_status
include/internal_api/status
gofer.switch
plumber.pipeline
plumber_w_f.workflow
user
repository_integrator
repository
projecthub
gofer.dt
secrethub
rbac
health
'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source -I /home/protoc/source/include --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/$element.proto

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p "$(dirname /home/protoc/code/lib/internal_api/$element)"
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/internal_api/$element.pb.ex \;
done
