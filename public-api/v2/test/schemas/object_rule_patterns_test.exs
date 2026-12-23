defmodule PublicAPI.Schemas.ObjectRulePatternsTest do
  @moduledoc """
  Object rules are applied by another service. An expression that is valid there has to be
  taken here, in requests and in answers.
  """
  use ExUnit.Case, async: true

  alias PublicAPI.Schemas.DeploymentTargets.DeploymentTarget.ObjectRule.RegexValidator

  @valid [
    "",
    "main",
    "^main$",
    "^(main|master)$",
    "^feature/.*",
    "rel-.*",
    "release/v?\\d+(\\.\\d+){1,2}",
    "^(?!dependabot/).*",
    "\\d{4}-\\d{2}-\\d{2}",
    "(?i)hotfix",
    "a||b",
    "(?:a|b)+",
    "(?<=v)\\d+",
    "(?<name>a)\\k<name>",
    "\\p{L}+",
    "[[:alpha:]]+",
    "[a-z0-9-_]+",
    "[\\w.-]+",
    "[\\w-]+",
    "\\Qa[b\\E",
    "é",
    "^(a+)+$",
    "a{1",
    "{",
    "\\_",
    "\\/",
    # a hyphen between a class and another character
    "[\\w-.]+",
    "^feature/[\\w-.]+$",
    "[\\w-/]+",
    "[\\d-_]",
    "[\\s-z]",
    "[^\\w-.]",
    "[[:alnum:]-_]",
    "[\\p{L}-_]",
    "[\\w-a-z]",
    # letters and digits that need no escape
    "\\i",
    "\\y",
    "release\\8",
    "[\\i-z]",
    "[\\B]",
    # counts without a lower end or with spaces
    "a{,3}",
    "{,3}",
    "{1, 3}",
    "({ 1 })",
    "a{ 1 , 3 }"
  ]

  @invalid [
    "*",
    "+",
    "?a",
    "(",
    ")",
    "(a",
    "a)",
    "[",
    "[a",
    "[]",
    "[z-a]",
    "[a-\\d]",
    "[[:foo:]]",
    "\\",
    "a\\",
    "a{2,1}",
    "a**",
    "\\1",
    "\\k<name>",
    "\\p{Foo}",
    "(?<=a+)b",
    "(?z)a",
    "(?<1n>a)",
    "\\u0041"
  ]

  for pattern <- @valid do
    @pattern pattern
    test "takes #{inspect(pattern)}" do
      assert {:ok, %{match_mode: "REGEX", pattern: @pattern}} = cast("REGEX", @pattern)
    end
  end

  for pattern <- @invalid do
    @pattern pattern
    test "refuses #{inspect(pattern)}" do
      assert {:error, [error]} = cast("REGEX", @pattern)
      assert OpenApiSpex.Cast.Error.message(error) == "Invalid format. Expected \"Invalid regex\""
      assert {:ok, %{"pattern" => @pattern}} = cast("EXACT", @pattern)
    end
  end

  defp cast(match_mode, pattern) do
    schema = %OpenApiSpex.Schema{
      type: :object,
      "x-validate": RegexValidator,
      properties: %{
        match_mode: %OpenApiSpex.Schema{type: :string, enum: ~w(EXACT REGEX)},
        pattern: %OpenApiSpex.Schema{type: :string}
      }
    }

    OpenApiSpex.Cast.cast(schema, %{"match_mode" => match_mode, "pattern" => pattern})
  end
end
