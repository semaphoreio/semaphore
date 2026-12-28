defmodule DefinitionValidator.ErrorText do
  @moduledoc """
  Turns the errors of a pipeline file into the text that users see and that is stored.

  It is the text of `inspect/1` up to Elixir 1.14, which is also what the texts are searched for.
  Newer versions write charlists in another way, leave out other parts of long errors, and
  don't sort the keys of maps and exceptions.
  """

  @limit 50

  # Not part of what a struct says: marks of the language and of the protobuf library
  @hidden_fields [:__struct__, :__exception__, :__protobuf__, :__unknown_fields__]

  def format(error), do: error |> print(@limit) |> IO.iodata_to_binary()

  @doc """
  The text of an exception, also as it was up to Elixir 1.14.
  """
  def message(%BadBooleanError{operator: operator, term: term}),
    do: ~s(expected a boolean on left-side of "#{operator}", got: #{format(term)})

  def message(exception) do
    case Exception.message(exception) do
      "errors were found at the given arguments" <> _details -> "argument error"
      text -> text
    end
  end

  defp print(list, limit) when length(list) >= 0 do
    cond do
      Keyword.keyword?(list) -> inspect(list, limit: limit)
      List.ascii_printable?(list) -> ["'", list |> to_string() |> escape(), "'"]
      true -> ["[", print_each(list, limit, &print/2), "]"]
    end
  end

  defp print(tuple, limit) when is_tuple(tuple),
    do: ["{", tuple |> Tuple.to_list() |> print_each(limit, &print/2), "}"]

  defp print(%name{} = struct, limit) do
    if Inspect.impl_for(struct) == Inspect.Any,
      do: ["%", inspect(name), struct |> Map.drop(@hidden_fields) |> print_map(limit)],
      else: inspect(struct, limit: limit)
  end

  defp print(map, limit) when is_map(map), do: ["%", print_map(map, limit)]

  defp print(term, limit), do: inspect(term, limit: limit)

  defp print_map(map, limit) do
    print_pair = if map |> Map.keys() |> Enum.all?(&is_atom/1), do: &print_field/2, else: &print_pair/2
    ["{", map |> Enum.sort() |> print_each(limit, print_pair), "}"]
  end

  defp print_pair({key, value}, limit), do: [print(key, limit), " => ", print(value, limit)]

  defp print_field({key, value}, limit),
    do: [key |> inspect() |> String.trim_leading(":"), ": ", print(value, limit)]

  # Each element has a smaller limit than the one before
  defp print_each(terms, limit, print) do
    texts =
      terms
      |> Enum.take(limit)
      |> Enum.with_index(1)
      |> Enum.map(fn {term, index} -> print.(term, limit - index) end)

    rest = if length(terms) > limit, do: ["..."], else: []
    Enum.intersperse(texts ++ rest, ", ")
  end

  # From the text in double quotes to the one in single quotes
  defp escape(text) do
    quoted = inspect(text, printable_limit: :infinity)

    ~r/\\.|'/s
    |> Regex.replace(binary_part(quoted, 1, byte_size(quoted) - 2), fn
      "\\\"" -> "\""
      "'" -> "\\'"
      other -> other
    end)
  end
end
