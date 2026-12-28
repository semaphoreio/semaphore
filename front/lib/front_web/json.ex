defmodule FrontWeb.Json do
  @moduledoc """
  Writes the JSON of the answers.

  Of a protobuf message only its fields are written, and not what the library keeps next to them.
  Of a failed call only the status and the message are.
  """

  @not_fields [:__struct__, :__unknown_fields__, :__protobuf__]

  def encode_to_iodata!(data), do: data |> only_fields() |> Poison.encode_to_iodata!()
  def encode!(data, options \\ []), do: data |> only_fields() |> Poison.encode!(options)
  defdelegate decode!(json), to: Poison

  defp only_fields(message = %{__unknown_fields__: _}),
    do: message |> Map.drop(@not_fields) |> only_fields()

  defp only_fields(error = %GRPC.RPCError{details: _}),
    do: error |> Map.delete(:details) |> only_fields()

  defp only_fields(map) when is_map(map),
    do: :maps.map(fn _key, value -> only_fields(value) end, map)

  defp only_fields(list) when is_list(list), do: Enum.map(list, &only_fields/1)
  defp only_fields(value), do: value
end
