defmodule Scheduler.Utils.InputFormat do
  @moduledoc """
  Checks the values of task parameters against the patterns that users saved for them.

  The patterns are written for PCRE, the regex engine up to OTP 27. The one of OTP 28, PCRE2,
  refuses some of them and reads others in another way, so they are rewritten to what they mean.
  Only the original text is saved, and the limits of `Util.SafeRegex` are for that text.
  """

  alias Util.SafeRegex

  def validate_pattern(pattern) when is_binary(pattern) and pattern != "" do
    if byte_size(pattern) > SafeRegex.max_pattern_length() do
      {:error, :pattern_too_long}
    else
      with {:ok, _compiled} <- compile(pattern), do: :ok
    end
  end

  def match(pattern, value) when is_binary(pattern) and is_binary(value) do
    cond do
      byte_size(pattern) > SafeRegex.max_pattern_length() -> {:error, :pattern_too_long}
      byte_size(value) > SafeRegex.max_value_length() -> {:error, :value_too_long}
      true -> run(pattern, value)
    end
  end

  # The engine gives up after too many steps, and that is no match
  defp run(pattern, value) do
    with {:ok, compiled} <- compile(pattern),
         do: {:ok, :re.run(value, compiled, capture: :none) == :match}
  end

  defp compile(pattern), do: pattern |> keep_braces() |> compile(byte_size(pattern))

  # Only "{3}", "{3,}" and "{3,5}" repeat, "{,3}" and "{3, 5}" are text. Quoted text and escaped
  # characters are stepped over.
  defp keep_braces(pattern) do
    ~r/\\Q.*?(?:\\E|\z)|\\.|\{(?=[\d, \t]*\})(?!\d+(?:,\d*)?\})/s
    |> Regex.replace(pattern, fn
      "{" -> "\\{"
      other -> other
    end)
  end

  defp compile(pattern, repairs_left) do
    with {:error, {message, position}} when repairs_left > 0 <- :re.compile(pattern),
         {:ok, repaired} <- repair(to_string(message), pattern, position) do
      compile(repaired, repairs_left - 1)
    else
      {:ok, compiled} -> {:ok, compiled}
      _error -> {:error, :invalid_pattern}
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
      {:ok,
       binary_slice(pattern, 0, position) <> new <> binary_slice(pattern, (position + 1)..-1//1)}
    else
      :error
    end
  end
end
