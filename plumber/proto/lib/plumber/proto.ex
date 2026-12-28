defmodule Plumber.Proto do
  @moduledoc """
  Builds protobuf messages from maps, and turns messages into maps.

  Enums are numbers in a message, and atoms with their names in a map.

  Functions in `transformations` replace the values of all fields of one type. The keys are the
  modules of messages or enums, the values are functions or `{module, function}` tuples, which are
  called with the name of the field and its value.
  """

  alias Plumber.Grpc.Messages

  # The files for the internal services have text as bytes, see scripts/internal_protos.sh
  @text [:string, :bytes]
  @integers [:int32, :int64, :uint32, :uint64, :sint32, :sint64]
  @floats [:fixed32, :fixed64, :sfixed32, :sfixed64, :float, :double]

  @doc """
  Returns a message with the given values. The other fields have their defaults, and values that
  the message has no field for are ignored. Values inside of other messages stay as they are.
  """
  def new(module, values \\ [])
  def new(module, values) when is_atom(module), do: struct(defaults(module), values)
  def new(values, module) when is_atom(module), do: struct(defaults(module), values)

  @doc """
  Like `deep_new!/3`, but returns `{:ok, message}` or `{:error, exception}`.
  """
  def deep_new(values, module, opts \\ []) do
    {:ok, deep_new!(values, module, opts)}
  rescue
    error -> {:error, error}
  end

  @doc """
  Builds a message and all messages in it from maps. Raises if a value has the wrong type.

  Options: `transformations`, and `string_keys_to_atoms: true` to read fields with text as key.
  """
  def deep_new!(values, module, opts \\ [])

  def deep_new!(module, values, opts) when is_atom(module), do: build(module, values, "", opts)
  def deep_new!(values, module, opts), do: build(module, values, "", opts)

  @doc """
  Like `to_map!/2`, but returns `{:ok, map}` or `{:error, exception}`.
  """
  def to_map(message, opts \\ []) do
    {:ok, to_map!(message, opts)}
  rescue
    error -> {:error, error}
  end

  @doc """
  Turns a message and all messages in it into maps. Raises for an enum value without a name.

  Options: `transformations`, and `string_keys: true` to get text as keys.
  """
  def to_map!(message, opts \\ [])
  def to_map!(message, opts) when is_struct(message), do: read(message, "", opts)
  def to_map!(other, _opts), do: raise("Not a valid Proto struct: #{inspect(other)}")

  @doc """
  Turns a message and all messages in it into maps with text as keys, as they are stored in the
  database. Unlike in `to_map!/2`, enums stay numbers.
  """
  def to_stored_map(message = %module{}) do
    for {_number, %{name_atom: name}} <- module.__message_props__().field_props, into: %{} do
      {Atom.to_string(name), message |> Map.get(name) |> to_stored_value()}
    end
  end

  @doc """
  Returns the name for a number of an enum. Raises if there is none.
  """
  def enum_name!(enum, number) do
    case enum.key(number) do
      name when is_atom(name) -> name
      _number -> raise ArgumentError, "no name for #{number} in #{inspect(enum)}"
    end
  end

  # In the library, the default of an enum is a name
  defp defaults(module) do
    module |> struct() |> Messages.enums_to_numbers()
  end

  # Maps to messages

  defp build(module, values, name, opts) when is_list(values) or is_map(values) or is_nil(values) do
    case transformation(module, opts) do
      nil -> new(module, build_fields(module, values, name, opts))
      function -> new(module, call(function, name, values))
    end
  end

  defp build(module, value, name, _opts), do: refuse!(name, module, value)

  defp build_fields(module, nil, name, _opts), do: refuse!(name, module, nil)

  defp build_fields(module, values, _name, opts) do
    props = module.__message_props__()

    Enum.map(values, fn {key, value} ->
      name = field_name(key, props, opts)

      case props.field_tags[name] do
        nil -> {name, value}
        number -> {name, build_field(props.field_props[number], value, opts)}
      end
    end)
  end

  defp field_name(key, _props, _opts) when is_atom(key), do: key

  defp field_name(key, props, opts) do
    if opts[:string_keys_to_atoms] do
      names = Map.keys(props.field_tags) ++ Keyword.keys(props.oneof)
      Enum.find(names, &(Atom.to_string(&1) == key))
    end
  end

  defp build_field(%{repeated?: true}, nil, _opts), do: []

  defp build_field(field = %{repeated?: true}, values, opts),
    do: Enum.map(values, &build_value(field, enum(field), &1, opts))

  defp build_field(field, value, opts), do: build_value(field, enum(field), value, opts)

  defp build_value(field, nil, value, opts), do: build_typed(field.type, value, field, opts)

  defp build_value(field, enum, value, opts) do
    case transformation(enum, opts) do
      nil -> enum_number!(enum, value, field)
      function -> enum_number!(enum, call(function, field.name_atom, value), field)
    end
  end

  defp build_typed(:bool, value, _field, _opts) when is_boolean(value), do: value
  defp build_typed(type, value, _, _) when type in @text and is_binary(value), do: value
  defp build_typed(type, value, _, _) when type in @integers and is_integer(value), do: value
  defp build_typed(type, value, _, _) when type in @floats and is_float(value), do: value

  defp build_typed(type, value, field, opts) do
    if field.embedded?,
      do: build(type, value, field.name_atom, opts),
      else: refuse!(field.name_atom, type, value)
  end

  defp enum_number!(_enum, value, _field) when is_integer(value), do: value

  defp enum_number!(enum, value, field) when is_atom(value) do
    enum.__message_props__().field_tags[value] ||
      raise "Field '#{field.name_atom}': not valid enum key: '#{value}'"
  end

  defp enum_number!(enum, value, field), do: refuse!(field.name_atom, enum, value)

  defp refuse!(name, type, value) when type in @text, do: refuse!(name, "string", value)
  defp refuse!(name, :bool, value), do: refuse!(name, "boolean", value)
  defp refuse!(name, type, value) when is_atom(type), do: refuse!(name, inspect(type), value)

  defp refuse!(name, type, value),
    do: raise("Field: '#{name}': Expected #{type} argument, got '#{inspect(value)}'")

  # Messages to maps

  defp to_stored_value(message) when is_struct(message), do: to_stored_map(message)
  defp to_stored_value(values) when is_list(values), do: Enum.map(values, &to_stored_value/1)
  defp to_stored_value(value), do: value

  defp read(message = %module{}, name, opts) do
    case transformation(module, opts) do
      nil -> read_fields(message, opts)
      function -> call(function, name, message)
    end
  end

  defp read(values, name, opts) when is_list(values), do: Enum.map(values, &read(&1, name, opts))

  defp read(map, name, opts) when is_map(map),
    do: Map.new(map, fn {key, value} -> {key, read(value, name, opts)} end)

  defp read(value, _name, _opts), do: value

  defp read_fields(message = %module{}, opts) do
    for {_number, field} <- module.__message_props__().field_props, into: %{} do
      name = if opts[:string_keys], do: Atom.to_string(field.name_atom), else: field.name_atom
      value = Map.get(message, field.name_atom)

      case enum(field) do
        nil -> {name, read(value, field.name_atom, opts)}
        enum when is_list(value) -> {name, Enum.map(value, &enum_name(enum, name, &1, opts))}
        enum -> {name, enum_name(enum, name, value, opts)}
      end
    end
  end

  # A message that was built or read by the library alone has the names already
  defp enum_name(enum, name, value, opts) when is_atom(value),
    do: enum_name(enum, name, enum.value(value), opts)

  defp enum_name(enum, name, value, opts) do
    case transformation(enum, opts) do
      nil -> enum_name!(enum, value)
      function -> call(function, name, value)
    end
  end

  # Both

  defp enum(%{type: {:enum, enum}}), do: enum
  defp enum(_field), do: nil

  defp transformation(module, opts), do: opts |> Keyword.get(:transformations, %{}) |> Map.get(module)

  defp call({module, function}, name, value), do: apply(module, function, [name, value])
  defp call(function, name, value), do: function.(name, value)
end
