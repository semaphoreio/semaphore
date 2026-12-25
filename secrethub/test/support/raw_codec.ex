defmodule Support.RawCodec do
  @moduledoc """
  Sends requests that the generated messages can't express: bytes go out as they are, and a
  struct gets a field that nobody knows at its end.
  """

  @behaviour GRPC.Codec

  def name, do: "proto"

  def encode(bytes, _opts \\ [])
  def encode(bytes, _opts) when is_binary(bytes), do: bytes
  def encode(message = %module{}, _opts), do: module.encode(message) <> unknown_field()

  def decode(bytes, module), do: module.decode(bytes)

  @doc "Field 200 with the text `later`, which no message of today has."
  def unknown_field, do: varint(200 * 8 + 2) <> <<5, "later">>

  @doc "A message as field `number` of another one."
  def field(number, bytes) when number < 16,
    do: <<number * 8 + 2>> <> varint(byte_size(bytes)) <> bytes

  defp varint(number) when number < 128, do: <<number>>
  defp varint(number), do: <<rem(number, 128) + 128>> <> varint(div(number, 128))
end
