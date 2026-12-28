defmodule Zebra.Grpc.Messages do
  @moduledoc """
  The codec for the calls to other services, with what the API relies on in protobuf messages.

  A request with a value of the wrong type, or with none, is refused. The protobuf library
  leaves such a field out, so the receiver can't tell it from an empty one. A number that is too
  large for its type is sent without its upper bits. The library raises for it.

  The enums of a reply are numbers, also the ones that have a name.
  """

  @behaviour GRPC.Codec

  @bits %{int32: 32, uint32: 32, int64: 64, uint64: 64}

  @impl true
  defdelegate name, to: GRPC.Codec.Proto

  @impl true
  def encode(message, opts \\ []), do: message |> check!() |> GRPC.Codec.Proto.encode(opts)

  @impl true
  def decode(binary, module), do: binary |> GRPC.Codec.Proto.decode(module) |> enums_to_numbers()

  @doc "Returns the message to send, or raises if a field has a value that its type doesn't allow."
  def check!(message) do
    validate!(message)
    convert(message, &is_map_key(@bits, &1), &fit/2)
  end

  defp validate!(message = %module{}) do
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
    validate!(value)
    true
  end

  defp valid?(_module, _value), do: false

  defp fit(type, value) when type in [:int32, :int64] do
    bits = @bits[type]
    <<number::signed-size(^bits)>> = <<value::size(bits)>>
    number
  end

  defp fit(type, value) do
    bits = @bits[type]
    <<number::size(^bits)>> = <<value::size(bits)>>
    number
  end

  @doc "Returns the message with the number of every enum value, instead of its name."
  def enums_to_numbers(message), do: convert(message, &match?({:enum, _enum}, &1), &number/2)

  defp number({:enum, enum}, value) when is_atom(value), do: enum.value(value)
  defp number(_type, value), do: value

  @doc "Returns the name of an enum's number, and raises for a number that has none."
  def name!(enum, number) do
    case enum.key(number) do
      name when is_atom(name) -> name
      _ -> raise ArgumentError, "#{inspect(enum)} has no name for #{inspect(number)}"
    end
  end

  # Applies the function to all values of the chosen types, also in lists and in messages in the
  # message.
  defp convert(message = %module{}, type?, fun) do
    props = module.__message_props__()

    fields =
      for {_number, %{name_atom: name} = field} <- props.field_props,
          type?.(field.type) or field.embedded? or field.map?,
          is_map_key(message, name),
          do: {name, convert_field(field, Map.get(message, name), type?, fun)}

    oneofs =
      for {oneof, _index} <- props.oneof,
          {name, value} <- List.wrap(Map.get(message, oneof)),
          type = props.field_props[props.field_tags[name]].type,
          do: {oneof, {name, convert_value(type, value, type?, fun)}}

    struct(message, fields ++ oneofs)
  end

  defp convert_field(%{map?: true, type: type}, map, type?, fun) do
    value_type = type.__message_props__().field_props[2].type
    Map.new(map, fn {key, value} -> {key, convert_value(value_type, value, type?, fun)} end)
  end

  defp convert_field(%{type: type}, value, type?, fun),
    do: convert_value(type, value, type?, fun)

  defp convert_value(type, values, type?, fun) when is_list(values),
    do: Enum.map(values, &convert_value(type, &1, type?, fun))

  defp convert_value(_type, value, type?, fun) when is_struct(value),
    do: convert(value, type?, fun)

  defp convert_value(type, value, type?, fun),
    do: if(value != nil and type?.(type), do: fun.(type, value), else: value)
end
