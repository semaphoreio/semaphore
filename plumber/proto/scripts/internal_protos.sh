#!/usr/bin/env sh
list='artifacthub
feature
gofer.dt
gofer.switch
health
include/internal_api/response_status
include/internal_api/status
organization
paparazzo.snapshot
plumber.admin
plumber.pipeline
plumber_w_f.workflow
pre_flight_checks_hub
projecthub
repo_proxy
repository
repository_integrator
task
usage
user
'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source -I /home/protoc/source/include --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/$element.proto

  # Text is passed on as it is. The library refuses a whole message if one text in it isn't
  # valid UTF-8, and names and contents of files don't have to be.
  find $out -name '*.pb.ex' -exec sed -i 's/type: :string/type: :bytes/' {} \;

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p "$(dirname /home/protoc/code/lib/internal_api/$element)"
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/internal_api/$element.pb.ex \;
done
