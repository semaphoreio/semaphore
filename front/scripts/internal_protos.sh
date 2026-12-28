#!/usr/bin/env sh
list='dashboardhub
audit
repo_proxy
branch
include/internal_api/response_status
include/internal_api/status
periodic_scheduler
plumber.pipeline
plumber_w_f.workflow
user
projecthub
organization
guard
artifacthub
server_farm.job
task
gofer.dt
gofer.switch
groups
loghub
loghub2
repository
self_hosted
billing
repository_integrator
pre_flight_checks_hub
velocity
okta
rbac
permission_patrol
secrethub
feature
superjerry
instance_config
usage
scouter
license
service_account'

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
