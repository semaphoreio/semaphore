defmodule Gofer.Grpc.MessageBuilder do
  @moduledoc """
  Builds a protobuf message, with the messages in it, from a map.

  Keys that the message doesn't have are ignored, `nil` becomes the default of the field, and
  enums become numbers. A value of the wrong type is an error.

  `transformations` has a function for each message or enum that needs its own reading. It gets
  the name of the field and the value, also when that is `nil`.
  """

  @integers [:int32, :int64, :uint32, :uint64, :sint32, :sint64]

  def build(module, map) do
    {:ok, build!(module, map)}
  rescue
    error -> {:error, error}
  end

  def build!(module, map, transformations \\ %{}) do
    fields =
      for {_number, field} <- module.__message_props__().field_props,
          {:ok, value} <- [Map.fetch(map, field.name_atom)] do
        {field.name_atom, read(field, value, transformations)}
      end

    struct!(module, fields)
  end

  defp read(%{repeated?: true}, nil, _transformations), do: []

  defp read(field = %{repeated?: true}, values, transformations),
    do: Enum.map(values, &read(%{field | repeated?: false}, &1, transformations))

  defp read(field = %{type: {:enum, enum}}, value, transformations),
    do: enum_number(field, enum, transform(enum, field, value, transformations))

  defp read(field = %{embedded?: true, type: module}, value, transformations) do
    case transform(module, field, value, transformations) do
      message = %{__struct__: ^module} -> message
      map when is_map(map) -> build!(module, map, transformations)
      nil -> nil
      _ -> invalid!(field, value)
    end
  end

  defp read(%{type: :string}, nil, _transformations), do: ""
  defp read(%{type: :string}, value, _transformations) when is_binary(value), do: value
  defp read(%{type: :bool}, nil, _transformations), do: false
  defp read(%{type: :bool}, value, _transformations) when is_boolean(value), do: value
  defp read(%{type: type}, nil, _transformations) when type in @integers, do: 0

  defp read(%{type: type}, value, _transformations) when type in @integers and is_integer(value),
    do: value

  defp read(field, value, _transformations), do: invalid!(field, value)

  defp transform(module, field, value, transformations) do
    case transformations do
      %{^module => transformation} -> transformation.(field.name_atom, value)
      _ -> value
    end
  end

  defp enum_number(_field, _enum, nil), do: 0
  defp enum_number(_field, _enum, value) when is_integer(value), do: value

  defp enum_number(field, enum, value) do
    Enum.find_value(enum.__message_props__().field_tags, fn {name, number} ->
      if to_string(name) == to_string(value), do: number
    end) || invalid!(field, value)
  end

  defp invalid!(field, value) do
    raise ArgumentError,
          "Field: '#{field.name_atom}': Expected #{inspect(field.type)}, got '#{inspect(value)}'"
  end
end
