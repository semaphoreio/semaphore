#!/usr/bin/env sh

list='
secrets.v1beta
project_secrets.v1
'

for element in $list;do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/semaphore/$element.proto

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p /home/protoc/code/lib/public_api/semaphore
  find $out -name '*.pb.ex' -exec mv {} /home/protoc/code/lib/public_api/semaphore/$element.pb.ex \;
done

# The content of a secret can be any bytes. A text field refuses bytes that aren't valid UTF-8,
# and its error has the whole value in it.
sed -i '/defmodule .*Secret\.\(EnvVar\|File\) do/,/^end/ s/type: :string/type: :bytes/' /home/protoc/code/lib/public_api/semaphore/*.pb.ex
