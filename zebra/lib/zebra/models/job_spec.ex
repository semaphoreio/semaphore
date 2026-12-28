defmodule Zebra.Models.JobSpec do
  @moduledoc """
  A job's spec as it is kept in the database: a map with the names of the message's fields.
  """

  alias Semaphore.Jobs.V1alpha.Job.Spec

  @doc "Returns the map to store for a message, or for a message without some of its fields."
  def encode(spec), do: spec |> plain() |> Poison.encode!() |> Poison.decode!()

  # The library has keys of its own in a message
  defp plain(message = %{__unknown_fields__: _}),
    do: message |> Map.drop([:__struct__, :__unknown_fields__, :__protobuf__]) |> plain()

  defp plain(map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {key, value} -> {key, plain(value)} end)

  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(value), do: value

  @doc """
  Returns the message for a stored map.

  Keys that the message doesn't have are ignored, and `nil` becomes the default of the field. A
  value of the wrong type is an error.
  """
  def decode(map), do: build(Spec, map)

  defp build(module, map) do
    fields =
      for {_number, field} <- module.__message_props__().field_props,
          {:ok, value} <- [fetch(map, field.name_atom)],
          do: {field.name_atom, read(field, value)}

    struct!(module, fields)
  end

  # Stored maps have text as keys
  defp fetch(map, name) do
    with :error <- Map.fetch(map, Atom.to_string(name)), do: Map.fetch(map, name)
  end

  defp read(%{repeated?: true}, nil), do: []

  defp read(field = %{repeated?: true}, values),
    do: Enum.map(values, &read(%{field | repeated?: false}, &1))

  defp read(%{embedded?: true, type: module}, value) when is_map(value), do: build(module, value)
  defp read(%{type: :bytes}, nil), do: ""
  defp read(%{type: :bytes}, value) when is_binary(value), do: value

  defp read(field, value) do
    raise ArgumentError,
          "Field '#{field.name_atom}': expected #{inspect(field.type)}, got #{inspect(value)}"
  end
end
