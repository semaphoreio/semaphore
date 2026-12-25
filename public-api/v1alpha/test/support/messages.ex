defmodule Support.Messages do
  @moduledoc """
  Builds protobuf messages for tests in a way that every version of the library supports.
  """

  @doc "A message with these fields. The others have the default of their type."
  def build(module, fields \\ []), do: struct!(module.decode(""), fields)

  @doc "The same message as the receiver sees it."
  def received(module, fields \\ []),
    do: module |> build(fields) |> module.encode() |> module.decode()
end
