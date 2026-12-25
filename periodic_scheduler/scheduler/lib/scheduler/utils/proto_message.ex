defmodule Scheduler.Utils.ProtoMessage do
  @moduledoc """
  Builds a protobuf message, with all messages inside of it, from a map or an Ecto struct.

  Keys that the message doesn't have are ignored, `nil` becomes the default of the field, and
  the name of an enum value becomes its number. Other types and unknown names raise.
  A `oneof` isn't supported, because no message that this service builds has one.

  Options:
    * `:transformations` - a map with a `{module, function}` for each message type that needs its
      own reading. The function gets the name of the field and its value, also when that is `nil`.
    * `:string_keys_to_atoms` - has to be `true` if the keys are text
  """

  @integers [:int32, :int64, :uint32, :uint64, :sint32, :sint64]

  def build(values, module, opts \\ []) do
    {:ok, build!(values, module, opts)}
  rescue
    error -> {:error, error}
  end

  def build!(values, module, opts \\ []) do
    fields =
      for {_number, field} <- module.__message_props__().field_props,
          {:ok, value} <- [fetch(values, field.name_atom, opts)] do
        {field.name_atom, read(field, value, opts)}
      end

    struct!(module, fields)
  end

  defp fetch(values, name, opts) do
    with :error <- Map.fetch(values, name) do
      if opts[:string_keys_to_atoms], do: Map.fetch(values, Atom.to_string(name)), else: :error
    end
  end

  defp read(%{repeated?: true}, nil, _opts), do: []

  defp read(field = %{repeated?: true}, values, opts),
    do: Enum.map(values, &read(%{field | repeated?: false}, &1, opts))

  defp read(field = %{type: {:enum, enum}}, value, _opts), do: enum_number(field, enum, value)

  defp read(field = %{embedded?: true, type: module}, value, opts) do
    case opts[:transformations] do
      %{^module => {transformer, function}} ->
        transformer |> apply(function, [field.name_atom, value]) |> build!(module)

      _ when is_map(value) ->
        build!(value, module, opts)

      _ ->
        invalid!(field, value)
    end
  end

  defp read(%{type: :string}, nil, _opts), do: ""
  defp read(%{type: :string}, value, _opts) when is_binary(value), do: value
  defp read(%{type: :bool}, nil, _opts), do: false
  defp read(%{type: :bool}, value, _opts) when is_boolean(value), do: value
  defp read(%{type: type}, nil, _opts) when type in @integers, do: 0
  defp read(%{type: type}, value, _opts) when type in @integers and is_integer(value), do: value
  defp read(field, value, _opts), do: invalid!(field, value)

  defp enum_number(_field, _enum, value) when is_integer(value), do: value

  defp enum_number(field, enum, value) do
    Enum.find_value(enum.__message_props__().field_tags, fn {name, number} ->
      if to_string(name) == to_string(value), do: number
    end) || raise "Field '#{field.name_atom}': not valid enum key: '#{value}'"
  end

  defp invalid!(field, value) do
    raise "Field: '#{field.name_atom}': Expected #{inspect(field.type)}, got '#{inspect(value)}'"
  end
end
