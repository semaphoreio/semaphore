defmodule HooksProcessor.Hooks.Processing.RefPattern do
  @moduledoc """
  Compares the names of branches, tags and pull requests with the patterns in project settings.

  The patterns are written for PCRE, the regex engine up to OTP 27. The one of OTP 28, PCRE2,
  refuses some of them and reads others in another way, so they are rewritten to what they mean.
  """

  def matches?(pattern, name) do
    pattern
    |> keep_braces()
    |> compile!(byte_size(pattern))
    |> Regex.match?(name)
  rescue
    # The engine gives up after too many steps
    SystemLimitError -> false
  end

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

  defp repair("escape sequence is invalid in character class", pattern, position),
    do: replace(pattern, position - 2, "\\", "")

  defp repair(_message, _pattern, _position), do: :error

  defp replace(pattern, position, old, new) do
    if position >= 0 and binary_slice(pattern, position, 1) == old do
      {:ok, binary_slice(pattern, 0, position) <> new <> binary_slice(pattern, (position + 1)..-1//1)}
    else
      :error
    end
  end
end
