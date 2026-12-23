# protos.sh <output folder> <path of a .proto file, without the extension>...
set -e

output=/home/protoc/code/$1
shift

for element in "$@"; do
  echo "$element"
  out=$(mktemp -d)
  protoc -I /home/protoc/source -I /home/protoc/source/include --elixir_out=plugins=grpc:$out --plugin=/root/.mix/escripts/protoc-gen-elixir /home/protoc/source/$element.proto

  # The generator names the folders after the package. Here a file has the path of its source.
  mkdir -p "$(dirname $output/$element)"
  find $out -name '*.pb.ex' -exec mv {} $output/$element.pb.ex \;
done
