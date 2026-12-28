defmodule Front.Proto do
  @moduledoc """
  Turns protobuf messages into plain maps, and plain maps into protobuf messages.

  An enum value is an atom in the map and a number in the message. The option
  `transformations` maps a message or an enum to a function, `fun` or `{module, name}`. It gets
  the name of a field and its value, and what it returns is used instead of the value.
  """

  @integers [:int32, :int64, :uint32, :uint64, :sint32, :sint64]
  @floats [:fixed32, :fixed64, :sfixed32, :sfixed64, :float, :double]

  @doc """
  The name of an enum value, given as a number or a name. Raises if the enum has no such value.
  """
  def enum_key(value, enum) do
    Enum.find_value(names(enum), fn {name, number} -> value in [name, number] && name end) ||
      raise ArgumentError, "#{inspect(enum)} has no value #{inspect(value)}"
  end

  defp names(enum), do: enum.__message_props__().field_tags

  @doc "The fields of the message as a map. Fails for an enum value that has no name."
  def to_map(message, opts \\ []) do
    {:ok, to_map!(message, opts)}
  rescue
    e -> {:error, e}
  end

  def to_map!(message, opts \\ [])
  def to_map!(message, opts) when is_struct(message), do: plain(message, "", opts)
  def to_map!(other, _opts), do: raise("Not a valid Proto struct: #{inspect(other)}")

  defp plain(message = %module{}, name, opts) do
    transform(module, name, message, opts, fn message ->
      Map.new(module.__message_props__().field_props, fn {_number, field} ->
        {field.name_atom, plain_field(field, Map.get(message, field.name_atom), opts)}
      end)
    end)
  end

  defp plain(list, name, opts) when is_list(list), do: Enum.map(list, &plain(&1, name, opts))

  defp plain(map, _name, opts) when is_map(map),
    do: Map.new(map, fn {key, value} -> {key, plain(value, key, opts)} end)

  defp plain(value, _name, _opts), do: value

  defp plain_field(field, value, opts) do
    case type(field) do
      {:enum, enum} ->
        each(field, value, fn value ->
          transform(enum, field.name_atom, value, opts, &enum_key(&1, enum))
        end)

      _other ->
        plain(value, field.name_atom, opts)
    end
  end

  # Generated code has one of two forms for an enum.
  defp type(%{type: :enum, enum_type: enum}), do: {:enum, enum}
  defp type(%{type: type}), do: type

  @doc """
  Builds the message, and the messages in it, from a map. Keys that are not a field are ignored,
  and a value that is `nil` becomes the default of its type, except for enums and messages.
  """
  def deep_new(attrs, module) do
    {:ok, deep_new!(attrs, module)}
  rescue
    e -> {:error, e}
  end

  def deep_new!(module, attrs) when is_atom(module), do: build(attrs, module, "")
  def deep_new!(attrs, module), do: build(attrs, module, "")

  defp build(attrs, module, _name) when is_list(attrs) or is_map(attrs) do
    fields = module.__message_props__()
    struct(module, Enum.map(attrs, &attribute(&1, fields)))
  end

  # Raises, because this isn't a list of fields
  defp build(nil, module, name), do: struct(module, {name, nil})
  defp build(attrs, _module, name), do: wrong_type!(name, "message", attrs)

  defp attribute({key, value}, fields) do
    case fields.field_props[fields.field_tags[key]] do
      nil -> {key, value}
      field -> {key, build_field(field, value)}
    end
  end

  defp build_field(%{repeated?: true}, nil), do: []
  defp build_field(field, value), do: each(field, value, &build_value(type(field), &1, field))

  defp build_value({:enum, _enum}, value, _field) when is_integer(value), do: value

  defp build_value({:enum, enum}, value, field) do
    Enum.find_value(names(enum), fn {name, number} ->
      to_string(name) == to_string(value) && number
    end) || raise "Field '#{field.name_atom}': not valid enum key: '#{value}'"
  end

  defp build_value(:bool, nil, _field), do: false
  defp build_value(:bool, value, _field) when is_boolean(value), do: value
  defp build_value(:bool, value, field), do: wrong_type!(field.name_atom, "boolean", value)

  defp build_value(type, nil, _field) when type in [:string, :bytes], do: ""

  defp build_value(type, value, _field) when type in [:string, :bytes] and is_binary(value),
    do: value

  defp build_value(type, value, field) when type in [:string, :bytes],
    do: wrong_type!(field.name_atom, "string", value)

  defp build_value(type, nil, _field) when type in @integers or type in @floats, do: 0
  defp build_value(type, value, _field) when type in @integers and is_integer(value), do: value
  defp build_value(type, value, _field) when type in @floats and is_float(value), do: value

  defp build_value(type, value, field) when type in @integers or type in @floats,
    do: wrong_type!(field.name_atom, inspect(type), value)

  defp build_value(module, value, field), do: build(value, module, field.name_atom)

  defp wrong_type!(name, expected, value),
    do: raise("Field: '#{name}': Expected #{expected} argument, got '#{inspect(value)}'")

  defp each(%{repeated?: true}, values, fun), do: Enum.map(values, fun)
  defp each(_field, value, fun), do: fun.(value)

  defp transform(module, name, value, opts, default) do
    case opts |> Keyword.get(:transformations, %{}) |> Map.get(module) do
      nil -> default.(value)
      {module, function} -> apply(module, function, [name, value])
      function -> function.(name, value)
    end
  end
end
