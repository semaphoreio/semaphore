defmodule PipelinesAPI.Grpc.Messages do
  @moduledoc """
  What the API relies on in the protobuf messages that it sends and receives.

  A request with a value of the wrong type, or with none, is refused. The protobuf library
  leaves such a field out, so the receiver can't tell it from an empty one.

  The enums of a reply are numbers, also the ones that have a name.
  """

  def init(opts), do: opts

  def call(stream, request, next, _opts) do
    with {:ok, reply} <- next.(stream, check!(request)), do: {:ok, enums_to_numbers(reply)}
  end

  @doc "Returns the message, or raises if a field has a value that its type doesn't allow."
  def check!(message = %module{}) do
    props = module.__message_props__()

    for {_number, field} <- props.field_props,
        not valid_field?(field, Map.get(message, field.name_atom)) do
      raise Protobuf.InvalidError, message: "#{inspect(module)}##{field.name_atom} is invalid!"
    end

    for {oneof, _index} <- props.oneof, {name, value} <- List.wrap(Map.get(message, oneof)) do
      field = props.field_props[props.field_tags[name]]

      unless valid_field?(field, value) do
        raise Protobuf.InvalidError, message: ":#{name} of :#{oneof} is invalid"
      end
    end

    message
  end

  defp valid_field?(%{map?: true, type: type}, map) when is_map(map) do
    %{1 => key, 2 => value} = type.__message_props__().field_props
    Enum.all?(map, fn {k, v} -> valid?(key.type, k) and valid?(value.type, v) end)
  end

  defp valid_field?(%{repeated?: true, type: type}, values) when is_list(values),
    do: Enum.all?(values, &valid?(type, &1))

  defp valid_field?(%{repeated?: true}, _value), do: false

  # A message can be unset, and the fields of a oneof are not keys of the struct.
  defp valid_field?(%{embedded?: true}, nil), do: true
  defp valid_field?(%{oneof: oneof}, nil) when is_integer(oneof), do: true
  defp valid_field?(%{type: type}, value), do: valid?(type, value)

  defp valid?(:bytes, value), do: is_binary(value)
  defp valid?(:bool, value), do: is_boolean(value)
  defp valid?(type, value) when type in [:float, :double], do: is_number(value)

  defp valid?(type, value) when type in [:uint32, :uint64, :fixed32, :fixed64],
    do: is_integer(value) and value >= 0

  defp valid?(type, value)
       when type in [:int32, :int64, :sint32, :sint64, :sfixed32, :sfixed64],
       do: is_integer(value)

  # The value that an enum has when it isn't set is its name.
  defp valid?({:enum, enum}, value),
    do: is_integer(value) or (is_atom(value) and is_map_key(enum.mapping(), value))

  defp valid?(module, value) when is_struct(value, module) do
    check!(value)
    true
  end

  defp valid?(_module, _value), do: false

  @doc "Returns the message with the number of every enum value, instead of its name."
  def enums_to_numbers(message = %module{}) do
    props = module.__message_props__()

    fields =
      for {_number, %{name_atom: name} = field} <- props.field_props,
          has_enums?(field) and is_map_key(message, name),
          do: {name, field_numbers(field, Map.get(message, name))}

    oneofs =
      for {oneof, _index} <- props.oneof,
          {name, value} <- List.wrap(Map.get(message, oneof)),
          do: {oneof, {name, numbers(props.field_props[props.field_tags[name]].type, value)}}

    struct(message, fields ++ oneofs)
  end

  defp has_enums?(%{type: {:enum, _enum}}), do: true
  defp has_enums?(field), do: field.embedded? or field.map?

  defp field_numbers(%{map?: true, type: type}, map) do
    value_type = type.__message_props__().field_props[2].type
    Map.new(map, fn {key, value} -> {key, numbers(value_type, value)} end)
  end

  defp field_numbers(%{type: type}, value), do: numbers(type, value)

  defp numbers(type, values) when is_list(values), do: Enum.map(values, &numbers(type, &1))
  defp numbers({:enum, enum}, value) when is_atom(value), do: enum.value(value)
  defp numbers(_type, value) when is_struct(value), do: enums_to_numbers(value)
  defp numbers(_type, value), do: value
end
