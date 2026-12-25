defmodule PipelinesAPI.Util.Json do
  @moduledoc """
  Writes JSON with the keys of an object in a fixed order, from the last to the first.

  Only maps with text as keys have a fixed order on every Erlang version, so atoms are turned
  into text first. Protobuf messages are written with the fields of the message only, without
  what the library keeps in the struct for itself.
  """

  def encode!(value), do: value |> plain() |> Poison.encode!()

  defp plain(struct = %module{}) do
    if Code.ensure_loaded?(module) and function_exported?(module, :__message_props__, 0) do
      struct
      |> Map.from_struct()
      |> Map.reject(fn {key, _value} -> key |> Atom.to_string() |> String.starts_with?("__") end)
      |> plain()
    else
      struct
    end
  end

  defp plain(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), plain(value)} end)

  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(value), do: value
end
