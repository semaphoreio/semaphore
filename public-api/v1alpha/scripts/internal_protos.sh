#!/usr/bin/env sh
list='artifacthub
audit
billing
branch
feature
guard
gofer.dt
gofer.switch
include/internal_api/response_status
include/internal_api/status
organization
periodic_scheduler
plumber.pipeline
plumber_w_f.workflow
pre_flight_checks_hub
projecthub
rbac
repository_integrator
repo_proxy
secrethub
self_hosted
service_account
groups
server_farm.job
superjerry
user
velocity
loghub
loghub2
'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source -I /home/protoc/source/include --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/$element.proto

  # Text is passed on as it comes. As text, the library would refuse what isn't valid UTF-8.
  find $out -name '*.pb.ex' -exec sed -i 's/type: :string/type: :bytes/' {} \;

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p "$(dirname /home/protoc/code/lib/internal_api/$element)"
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/internal_api/$element.pb.ex \;
done
