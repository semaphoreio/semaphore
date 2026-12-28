list='
artifacthub
cache
chmura
feature
gofer.dt
rbac
health
include/internal_api/response_status
loghub2
organization
plumber_w_f.workflow
projecthub
repo_proxy
repository
repository_integrator
secrethub
self_hosted
server_farm.job
server_farm.mq.job_state_exchange
task
usage'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source -I /home/protoc/source/include --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/$element.proto

  # Text is passed on as it comes. As text, the library would refuse what isn't valid UTF-8.
  find $out -name '*.pb.ex' -exec sed -i 's/type: :string/type: :bytes/' {} \;

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p "$(dirname /home/protoc/code/lib/protos/internal_api/$element)"
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/protos/internal_api/$element.pb.ex \;
done
