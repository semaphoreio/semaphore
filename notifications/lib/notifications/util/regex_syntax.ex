defmodule Notifications.Util.RegexSyntax do
  @moduledoc """
  Compiles a pattern to see if it is valid. The database uses the pattern, Erlang only checks it.

  Erlang 28 refuses some spellings that are valid there: a hyphen after a character class in
  brackets, `[\\w-.]`, a backslash before a letter without a special meaning, `\\y`, and counts
  that were plain text, `{,3}` and `{1, 3}`, where there is nothing to repeat. They are changed
  here to spellings that both take, so use the result only to see if an expression is valid.
  """

  # escaped letters and digits that stood for themselves, outside and inside of brackets
  @outside ~c"ijmqyFIJMOTY89"
  @inside ~c"ijmqyzABCFGIJKMORTXYZ"
  @class ~c"dDhHsSvVwW"

  def compile(pattern), do: pattern |> outside("") |> Regex.compile()

  defp outside("\\Q" <> rest, done) do
    [quoted | rest] = String.split(rest, "\\E", parts: 2)
    outside(Enum.join(rest), done <> "\\Q" <> quoted <> "\\E")
  end

  defp outside(<<"\\", c, rest::binary>>, done) when c in @outside,
    do: outside(rest, <<done::binary, c>>)

  defp outside(<<"\\", c, rest::binary>>, done), do: outside(rest, <<done::binary, "\\", c>>)

  defp outside(pattern = "{" <> rest, done) do
    brace = if Regex.match?(new_count(), pattern), do: "\\{", else: "{"
    outside(rest, done <> brace)
  end

  # a closing bracket in the first place is a plain character
  defp outside("[^]" <> rest, done), do: brackets(rest, done <> "[^]")
  defp outside("[]" <> rest, done), do: brackets(rest, done <> "[]")
  defp outside("[" <> rest, done), do: brackets(rest, done <> "[")
  defp outside(<<c, rest::binary>>, done), do: outside(rest, <<done::binary, c>>)
  defp outside("", done), do: done

  defp brackets("]" <> rest, done), do: outside(rest, done <> "]")

  defp brackets("[:" <> rest, done) do
    case String.split(rest, ":]", parts: 2) do
      [name, rest] -> after_class(rest, done <> "[:" <> name <> ":]")
      [_] -> brackets(rest, done <> "[:")
    end
  end

  defp brackets(<<"\\", c, rest::binary>>, done) when c in @inside,
    do: brackets(rest, <<done::binary, c>>)

  defp brackets(<<"\\", c, rest::binary>>, done) when c in @class,
    do: after_class(rest, <<done::binary, "\\", c>>)

  defp brackets(<<"\\", c, "{", rest::binary>>, done) when c in ~c"pP" do
    [name | rest] = String.split(rest, "}", parts: 2)
    after_class(Enum.join(rest), <<done::binary, "\\", c, "{", name::binary, "}">>)
  end

  defp brackets(<<"\\", c, name, rest::binary>>, done) when c in ~c"pP",
    do: after_class(rest, <<done::binary, "\\", c, name>>)

  defp brackets(<<"\\", c, rest::binary>>, done), do: brackets(rest, <<done::binary, "\\", c>>)
  defp brackets(<<c, rest::binary>>, done), do: brackets(rest, <<done::binary, c>>)
  defp brackets("", done), do: done

  # counts that were plain text: `{,3}`, `{1, 3}` and `{ 1 }`
  defp new_count,
    do: ~r/\A\{(?!\d+(,\d*)?\})[ \t]*(\d+[ \t]*(,[ \t]*\d*)?|,[ \t]*\d+)[ \t]*\}/

  defp after_class("-" <> rest, done), do: brackets(rest, done <> "\\-")
  defp after_class(rest, done), do: brackets(rest, done)
end
