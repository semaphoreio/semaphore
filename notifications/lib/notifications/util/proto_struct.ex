defmodule Notifications.Util.ProtoStruct do
  @moduledoc """
  Builds a protobuf message from a map that is stored in the database.

  Keys that the message doesn't have are ignored, `nil` becomes the default of the field, and
  enums become numbers. A value of the wrong type is an error.

  `transformations` has a function for each message or enum that needs its own reading. It gets
  the name of the field and the stored value, also when that is `nil`.
  """

  @integers [:int32, :int64, :uint32, :uint64, :sint32, :sint64]

  def build!(module, map, transformations \\ %{}) do
    fields =
      for {_number, field} <- module.__message_props__().field_props,
          {:ok, value} <- [fetch(map, field.name_atom)] do
        {field.name_atom, read(field, value, transformations)}
      end

    struct!(module.new(), fields)
  end

  # Stored maps have text as keys
  defp fetch(map, name) do
    with :error <- Map.fetch(map, Atom.to_string(name)), do: Map.fetch(map, name)
  end

  defp read(%{repeated?: true}, nil, _transformations), do: []

  defp read(field = %{repeated?: true}, values, transformations),
    do: Enum.map(values, &read(%{field | repeated?: false}, &1, transformations))

  defp read(field = %{type: {:enum, enum}}, value, transformations) do
    value =
      case transformations do
        %{^enum => transformation} -> transformation.(field.name_atom, value)
        _ -> value
      end

    enum_number(field, enum, value)
  end

  defp read(field = %{embedded?: true, type: module}, value, transformations) do
    case transformations do
      %{^module => transformation} -> transformation.(field.name_atom, value)
      _ when is_map(value) -> build!(module, value, transformations)
      _ -> invalid!(field, value)
    end
  end

  defp read(%{type: :string}, nil, _transformations), do: ""
  defp read(%{type: :string}, value, _transformations) when is_binary(value), do: value
  defp read(%{type: type}, nil, _transformations) when type in @integers, do: 0

  defp read(%{type: type}, value, _transformations) when type in @integers and is_integer(value),
    do: value

  defp read(field, value, _transformations), do: invalid!(field, value)

  defp enum_number(_field, _enum, value) when is_integer(value), do: value

  defp enum_number(field, enum, value) do
    Enum.find_value(enum.__message_props__().field_tags, fn {name, number} ->
      if to_string(name) == to_string(value), do: number
    end) || invalid!(field, value)
  end

  defp invalid!(field, value) do
    raise ArgumentError,
          "Field '#{field.name_atom}': expected #{inspect(field.type)}, got #{inspect(value)}"
  end
end
