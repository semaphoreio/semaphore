defmodule Gofer.PromotionCondition do
  @moduledoc """
  Evaluates the condition of an automatic promotion.

  Comparisons with a pattern are answered here, everything else by `when`, which would give the
  pattern to the regex engine as it is. See `Gofer.RefPattern`.
  """

  alias Gofer.RefPattern
  alias When.Interpreter

  def evaluate(condition, params) do
    with {:ok, tree} <- When.ast(condition),
         result when is_boolean(result) <-
           tree |> answer_patterns(params) |> Interpreter.evaluate(params) do
      {:ok, result}
    end
  end

  # What can't be answered stays as it is, and `when` reports it
  defp answer_patterns(tree = {operator, value, pattern}, params) when operator in ["=~", "!~"] do
    with {:ok, value} <- text(value, params),
         {:ok, pattern} <- text(pattern, params) do
      (value != "" and RefPattern.matches?(pattern, value)) == (operator == "=~")
    else
      :error -> tree
    end
  rescue
    Regex.CompileError -> tree
  end

  defp answer_patterns({operator, left, right}, params) when operator in ["and", "or"],
    do: {operator, answer_patterns(left, params), answer_patterns(right, params)}

  defp answer_patterns(tree, _params), do: tree

  defp text({:keyword, name}, params), do: params |> Map.get(name) |> text(params)
  defp text(value, _params) when is_binary(value), do: {:ok, value}
  defp text(_value, _params), do: :error
end
