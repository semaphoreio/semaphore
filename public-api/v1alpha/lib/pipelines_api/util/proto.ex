defmodule PipelinesAPI.Util.Proto do
  @moduledoc """
  Turns protobuf messages into plain maps, and plain maps into protobuf messages.

  An enum value is an atom in the map and a number in the message. The option
  `transformations` maps a message or an enum to a function, `fun` or `{module, name}`. It gets
  the name of a field and its value, and what it returns is used instead of the value.
  """

  @doc "The fields of the message as a map. Fails for an enum value that has no name."
  def to_map(message, opts \\ []) do
    {:ok, to_map!(message, opts)}
  rescue
    e -> {:error, e}
  end

  def to_map!(message, opts \\ [])
  def to_map!(message, opts) when is_struct(message), do: plain(message, "", opts)
  def to_map!(other, _opts), do: raise("Not a valid Proto struct: #{inspect(other)}")

  defp plain(%module{} = message, name, opts) do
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

  defp plain_field(%{type: {:enum, enum}} = field, value, opts) do
    each(field, value, fn value ->
      transform(enum, field.name_atom, value, opts, &enum_name!(enum, &1))
    end)
  end

  defp plain_field(field, value, opts), do: plain(value, field.name_atom, opts)

  @doc """
  The name of an enum value, given as a number or a name. Raises if the enum has no such value.
  """
  def enum_name!(enum, value) do
    Enum.find_value(enum.mapping(), fn {name, number} -> value in [name, number] && name end) ||
      raise ArgumentError, "#{inspect(enum)} has no value #{inspect(value)}"
  end

  @doc """
  Builds the message, and the messages in it, from a map. Keys that are not a field are ignored.

  With `string_keys_to_atoms: true` the keys can be text as well.
  """
  def deep_new(attrs, module, opts \\ []) do
    {:ok, deep_new!(attrs, module, opts)}
  rescue
    e -> {:error, e}
  end

  def deep_new!(attrs, module, opts \\ [])

  def deep_new!(module, attrs, opts) when is_atom(module), do: build(attrs, module, "", opts)
  def deep_new!(attrs, module, opts), do: build(attrs, module, "", opts)

  defp build(attrs, module, name, opts)
       when is_list(attrs) or is_map(attrs) or is_nil(attrs) do
    attrs =
      transform(module, name, attrs, opts, fn attrs ->
        Enum.map(attrs, &attribute(&1, module.__message_props__(), opts))
      end)

    struct(module, attrs)
  end

  defp attribute({key, value}, props, opts) do
    case find_field(props, key, opts) do
      nil -> {key, value}
      field -> {field.name_atom, build_field(field, value, opts)}
    end
  end

  defp find_field(props, key, _opts) when is_atom(key),
    do: props.field_props[props.field_tags[key]]

  defp find_field(props, key, opts) do
    if Keyword.get(opts, :string_keys_to_atoms, false) do
      Enum.find_value(props.field_props, fn {_number, field} ->
        if Atom.to_string(field.name_atom) == key, do: field
      end)
    end
  end

  defp build_field(%{repeated?: true}, nil, _opts), do: []

  defp build_field(field, value, opts),
    do: each(field, value, &build_value(field.type, &1, field.name_atom, opts))

  defp build_value({:enum, enum}, value, name, opts) do
    transform(enum, name, value, opts, & &1) |> enum_number!(enum, name)
  end

  defp build_value(:bool, value, _name, _opts) when is_boolean(value), do: value
  defp build_value(:bool, value, name, _opts), do: wrong_type!(name, "boolean", value)

  defp build_value(:string, value, _name, _opts) when is_binary(value), do: value
  defp build_value(:string, value, name, _opts), do: wrong_type!(name, "string", value)

  defp build_value(type, value, _name, _opts)
       when type in [:int32, :int64, :uint32, :uint64] and is_integer(value),
       do: value

  defp build_value(type, value, _name, _opts)
       when type in [:float, :double] and is_float(value),
       do: value

  defp build_value(type, value, name, _opts)
       when type in [:int32, :int64, :uint32, :uint64, :float, :double],
       do: wrong_type!(name, inspect(type), value)

  defp build_value(module, value, name, opts), do: build(value, module, name, opts)

  defp enum_number!(value, _enum, _name) when is_integer(value), do: value

  defp enum_number!(value, enum, name) when is_atom(value) do
    enum.mapping()[value] || raise "Field '#{name}': not valid enum key: '#{value}'"
  end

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
