list='include/internal_api/response_status
include/internal_api/status
audit
user
projecthub
secrethub
organization
repository_integrator
rbac
feature
plumber.pipeline
plumber_w_f.workflow
gofer.dt
gofer.switch
artifacthub
branch
dashboardhub
permission_patrol
notifications
periodic_scheduler
repo_proxy
self_hosted
server_farm.job'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source -I /home/protoc/source/include --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/$element.proto

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p "$(dirname /home/protoc/code/lib/internal_api/$element)"
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/internal_api/$element.pb.ex \;
done
