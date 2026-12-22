defmodule Projecthub.RequestValidator do
  @moduledoc """
  Refuses a request that has a value of the wrong type, or none, in one of its fields.

  The protobuf library leaves such a field out of the message, so the receiver could not
  tell a missing or mistyped parameter from an empty one.
  """

  @spec validate!(struct()) :: struct()
  def validate!(%mod{} = message) do
    for {_number, prop} <- mod.__message_props__().field_props do
      unless valid_field?(prop, Map.get(message, prop.name_atom)) do
        raise Protobuf.InvalidError, message: "#{inspect(mod)}##{prop.name_atom} is invalid!"
      end
    end

    message
  end

  defp valid_field?(%{repeated?: true, type: type}, values) when is_list(values),
    do: Enum.all?(values, &valid?(type, &1))

  # A message can be unset, and the fields of a oneof are not keys of the struct.
  defp valid_field?(%{embedded?: true}, nil), do: true
  defp valid_field?(%{oneof: oneof}, nil) when is_integer(oneof), do: true
  defp valid_field?(%{type: type}, value), do: valid?(type, value)

  defp valid?(type, value) when type in [:string, :bytes], do: is_binary(value)
  defp valid?(:bool, value), do: is_boolean(value)
  defp valid?(type, value) when type in [:int32, :int64], do: is_integer(value)
  defp valid?({:enum, enum}, value), do: is_integer(value) or is_map_key(enum.mapping(), value)
  defp valid?(message, value), do: is_struct(value, message) and is_struct(validate!(value))
end
