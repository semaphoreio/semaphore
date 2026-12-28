#!/usr/bin/env sh
list='dashboards.v1alpha
notifications.v1alpha
jobs.v1alpha'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/semaphore/$element.proto

  # Text is passed on as it comes. As text, the library would refuse what isn't valid UTF-8.
  find $out -name '*.pb.ex' -exec sed -i 's/type: :string/type: :bytes/' {} \;

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p /home/protoc/code/lib/public_api/semaphore
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/public_api/semaphore/$element.pb.ex \;
done
