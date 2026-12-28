defmodule Block.RefPattern do
  @moduledoc """
  Compares the names of branches, tags and pull requests with patterns written by users.

  The patterns are written for PCRE, the regex engine up to OTP 27. The one of OTP 28, PCRE2,
  refuses some of them and reads others in another way, so they are rewritten to what they mean.
  """

  # In names, letters that aren't ASCII are compared byte by byte, and these bytes count as letters
  @letters [0xAA, 0xB5, 0xBA] ++ (Enum.to_list(0xC0..0xFF) -- [0xD7, 0xF7])
  @upper Enum.to_list(0xC0..0xDE) -- [0xD7]
  @word Enum.concat([?0..?9, ?A..?Z, [?_], ?a..?z, @letters])

  @posix %{
    "alpha" => Enum.concat([?A..?Z, ?a..?z, @letters]),
    "alnum" => Enum.concat([?0..?9, ?A..?Z, ?a..?z, @letters]),
    "lower" => Enum.concat(?a..?z, @letters -- @upper),
    "upper" => Enum.concat(?A..?Z, @upper),
    "punct" =>
      Enum.concat([?!..?/, ?:..?@, ?[..?`, ?{..?~, Enum.to_list(0xA0..0xFF) -- @letters]),
    "cntrl" => Enum.concat(0x00..0x1F, 0x7F..0x9F),
    "graph" => Enum.concat(?!..?~, 0xA0..0xFF),
    "print" => Enum.concat(?\s..?~, 0xA0..0xFF),
    "word" => @word,
    "ascii" => 0x00..0xFF
  }

  @sets for {name, bytes} <- @posix,
            {prefix, set} <- [{"", bytes}, {"^", Enum.to_list(0x00..0xFF) -- Enum.to_list(bytes)}],
            into: %{},
            do:
              {prefix <> name,
               "\\P{Any}" <> Enum.map_join(set, &("\\x" <> Base.encode16(<<&1>>)))}

  @doc """
  Raises `Regex.CompileError` if the pattern isn't valid.
  """
  def matches?(pattern, name) do
    regex = compile(pattern)

    Regex.match?(if(ascii?(name), do: regex, else: spell_out_classes(regex)), name)
  rescue
    # The engine gives up after too many steps
    SystemLimitError -> false
  end

  @doc """
  Raises `Regex.CompileError` if the pattern isn't valid.
  """
  def validate!(pattern) do
    compile(pattern)
    :ok
  end

  defp compile(pattern), do: pattern |> keep_braces() |> compile!(byte_size(pattern))

  # Only "{3}", "{3,}" and "{3,5}" repeat, "{,3}" and "{3, 5}" are text. Quoted text and escaped
  # characters are stepped over.
  defp keep_braces(pattern) do
    ~r/\\Q.*?(?:\\E|\z)|\\.|\{(?=[\d, \t]*\})(?!\d+(?:,\d*)?\})/s
    |> Regex.replace(pattern, fn
      "{" -> "\\{"
      other -> other
    end)
  end

  defp compile!(pattern, repairs_left) do
    with {:error, {message, position}} when repairs_left > 0 <- Regex.compile(pattern),
         {:ok, repaired} <- repair(to_string(message), pattern, position) do
      compile!(repaired, repairs_left - 1)
    else
      {:ok, regex} -> regex
      _error -> Regex.compile!(pattern)
    end
  end

  # "[\w-.]": a hyphen after a class can't be a range, so it is a hyphen
  defp repair("invalid range in character class", pattern, position),
    do: replace(pattern, position - 1, "-", "\\-")

  # "\i" or "[\B]": a letter that has no meaning with a backslash is that letter
  defp repair("unrecognized character follows \\", pattern, position),
    do: replace(pattern, position - 2, "\\", "")

  # but not as the end of a range, "[a-\B]" was never valid
  defp repair("escape sequence is invalid in character class", pattern, position) do
    if binary_part(pattern, 0, position - 2) =~ ~r/[^\[^\\]-\z/,
      do: :error,
      else: replace(pattern, position - 2, "\\", "")
  end

  defp repair(_message, _pattern, _position), do: :error

  defp replace(pattern, position, old, new) do
    if position in 0..(byte_size(pattern) - 1)//1 and binary_part(pattern, position, 1) == old do
      rest = binary_part(pattern, position + 1, byte_size(pattern) - position - 1)
      {:ok, binary_part(pattern, 0, position) <> new <> rest}
    else
      :error
    end
  end

  defp ascii?(name), do: for(<<byte <- name>>, byte > 0x7F, do: byte) == []

  defp spell_out_classes(regex) do
    case Regex.source(regex) do
      # Already told to go by the letters of all languages
      "(*U" <> _ -> regex
      source -> source |> any_case() |> outside("") |> Regex.compile!()
    end
  end

  # Both cases are the same class if the case doesn't count
  defp any_case(pattern = "(?i)" <> _),
    do: Regex.replace(~r/\[:(\^?)(?:upper|lower):\]/, pattern, "[:\\1alpha:]")

  defp any_case(pattern), do: pattern

  # Outside of brackets. A closing bracket in the first place is a plain character.
  defp outside("\\Q" <> rest, done), do: quoted(rest, done, &outside/2)
  defp outside("\\w" <> rest, done), do: outside(rest, done <> set("word"))
  defp outside("\\W" <> rest, done), do: outside(rest, done <> set("^word"))
  defp outside("\\b" <> rest, done), do: outside(rest, done <> boundary("=", "!"))
  defp outside("\\B" <> rest, done), do: outside(rest, done <> boundary("!", "="))
  defp outside(<<"\\c", c, rest::binary>>, done), do: outside(rest, <<done::binary, "\\c", c>>)
  defp outside(<<"\\", c, rest::binary>>, done), do: outside(rest, <<done::binary, "\\", c>>)
  defp outside("[^]" <> rest, done), do: inside(rest, done <> "[^]")
  defp outside("[]" <> rest, done), do: inside(rest, done <> "[]")

  defp outside(<<"[", c, rest::binary>>, done) when c in [?:, ?., ?=],
    do: inside(rest, <<done::binary, "[\\", c>>)

  defp outside("[" <> rest, done), do: inside(rest, done <> "[")

  defp outside("(?#" <> rest, done) do
    [comment | rest] = String.split(rest, ")", parts: 2)
    outside(Enum.join(rest), done <> "(?#" <> comment <> ")")
  end

  defp outside(<<c, rest::binary>>, done), do: outside(rest, <<done::binary, c>>)
  defp outside("", done), do: done

  defp inside("]" <> rest, done), do: outside(rest, done <> "]")
  defp inside("\\Q" <> rest, done), do: quoted(rest, done, &inside/2)
  defp inside("\\w" <> rest, done), do: after_class(rest, done <> @sets["word"])
  defp inside("\\W" <> rest, done), do: after_class(rest, done <> @sets["^word"])
  defp inside(<<"\\c", c, rest::binary>>, done), do: inside(rest, <<done::binary, "\\c", c>>)
  defp inside(<<"\\", c, rest::binary>>, done), do: inside(rest, <<done::binary, "\\", c>>)

  defp inside(pattern = "[:" <> rest, done) do
    case Regex.run(~r/\A\[:(\^?[a-z]+):\](.*)\z/s, pattern) do
      [_, name, rest] -> after_class(rest, done <> Map.get(@sets, name, "[:#{name}:]"))
      nil -> inside(rest, done <> "[:")
    end
  end

  defp inside(<<c, rest::binary>>, done), do: inside(rest, <<done::binary, c>>)
  defp inside("", done), do: done

  # A hyphen after a class is a hyphen, and must not make a range with the last byte of the set
  defp after_class("-" <> rest, done), do: inside(rest, done <> "\\-")
  defp after_class(rest, done), do: inside(rest, done)

  defp quoted(rest, done, continue) do
    [text | rest] = String.split(rest, "\\E", parts: 2)
    continue.(Enum.join(rest), done <> "\\Q" <> text <> "\\E")
  end

  defp set(name), do: "[" <> @sets[name] <> "]"

  # There is a letter on one side only, or for "\B" on both sides or none
  defp boundary(after_letter, after_other) do
    "(?:(?<=#{set("word")})(?#{after_other}#{set("word")})|(?<!#{set("word")})(?#{after_letter}#{set("word")}))"
  end
end
