defmodule Block.Conditions do
  @moduledoc """
  Evaluates the `when` conditions of pipelines, blocks and jobs.

  Comparisons with a pattern are answered here, everything else by `when`, which would give the
  pattern to the regex engine as it is. See `Block.RefPattern`.
  """

  alias Block.RefPattern
  alias When.{Interpreter, Lexer, Parser}

  @doc """
  Same results as `When.evaluate/3`. Raises `Regex.CompileError` if a pattern isn't valid.
  """
  def evaluate(condition, params, opts \\ []) do
    with {:ok, tokens} <- tokenize(condition),
         {:ok, tree} <- Parser.parse(tokens),
         result when is_boolean(result) <-
           tree |> answer_patterns(params) |> Interpreter.evaluate(params, opts) do
      {:ok, result}
    end
  end

  # The text of the error has the characters in single quotes, whatever the version of Elixir
  defp tokenize(condition) do
    with {:error, text} <- Lexer.tokenize(condition) do
      {:error, Regex.replace(~r/~c"((?:[^"\\]|\\.)*)"/s, text, fn _, chars -> "'#{requote(chars)}'" end)}
    end
  end

  defp requote(chars) do
    Regex.replace(~r/\\.|'/s, chars, fn
      "\\\"" -> "\""
      "'" -> "\\'"
      other -> other
    end)
  end

  # What can't be answered stays as it is, and `when` reports it
  defp answer_patterns(tree = {operator, value, pattern}, params) when operator in ["=~", "!~"] do
    case {text(pattern, params), text(value, params)} do
      {:error, _value} ->
        tree

      # The pattern has to be valid also if there is nothing to compare
      {{:ok, pattern}, :error} ->
        RefPattern.validate!(pattern)
        {operator, value, ""}

      {{:ok, pattern}, {:ok, value}} ->
        matches? = RefPattern.matches?(pattern, value) and value != ""
        matches? == (operator == "=~")
    end
  end

  defp answer_patterns({operator, left, right}, params) when operator in ["and", "or"],
    do: {operator, answer_patterns(left, params), answer_patterns(right, params)}

  defp answer_patterns(tree, _params), do: tree

  defp text({:keyword, name}, params), do: params |> Map.get(name) |> text(params)
  defp text(value, _params) when is_binary(value), do: {:ok, value}
  defp text(_value, _params), do: :error
end
