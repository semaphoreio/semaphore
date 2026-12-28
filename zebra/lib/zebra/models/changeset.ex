defmodule Zebra.Models.Changeset do
  @moduledoc """
  Casts text as it was given: only empty text counts as empty, and blank text only where a value
  is required. By default, Ecto drops blank text everywhere.
  """

  alias Ecto.Changeset

  def cast(data, params, fields) do
    Changeset.cast(data, params, fields, trim_values: fn _type, value -> value end)
  end

  def validate_required(changeset, fields) do
    fields
    |> Enum.filter(&blank?(Changeset.get_field(changeset, &1)))
    |> Enum.reduce(changeset, &Changeset.put_change(&2, &1, nil))
    |> Changeset.validate_required(fields)
  end

  defp blank?(value), do: is_binary(value) and String.trim_leading(value) == ""
end
