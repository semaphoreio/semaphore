defmodule Scheduler.Periodics.Model.ParameterPatternsTest do
  @moduledoc """
  The format of a task parameter is a pattern that was saved some time ago. It is checked again
  on every save and on every manual run, so each pattern has to keep the meaning it has.
  """

  use ExUnit.Case, async: true

  alias Scheduler.Actions.RunNowImpl
  alias Scheduler.Periodics.Model.PeriodicsParam

  @long_value "feature/" <> String.duplicate("long-name-", 25)

  @patterns [
    # Anchors, and matching anywhere in the value
    {".*", "feature/x", true},
    {"master", "not-master-2", true},
    {"^master$", "not-master-2", false},
    {"^master$", "master", true},
    {"^release-.*", "pre-release-1", false},
    {"\\Av1\\z", "v1", true},
    {"^", "v1", true},
    {"^$", "v1", false},
    {"^a$", "a\nb", false},
    {"(?m)^a$", "a\nb", true},
    {"^.*$", "a\nb", false},
    {"(?s)^.*$", "a\nb", true},
    # Alternation, repetition and groups
    {"^(master|develop)$", "develop", true},
    {"^(master|develop)$", "development", false},
    {"^master|develop$", "master-2", true},
    {"^(?:feature|fix)\\/.+$", "fix/42", true},
    {"^v\\d+\\.\\d+\\.\\d+$", "v1.20.5", true},
    {"^v\\d+\\.\\d+\\.\\d+$", "v1.20.5-rc.1", false},
    {"^v\\d{1,3}$", "v1000", false},
    {"^v\\d{2,}$", "v1000", true},
    {"^(\\w+)-\\1$", "a1-a1", true},
    {"^(\\w+)-\\1$", "a1-a2", false},
    {"^(?<major>\\d+)\\.\\g{major}$", "3.3", true},
    {"^a++b$", "aab", true},
    # Looking around, and options inside of the pattern
    {"^(?!wip).+$", "wip-1", false},
    {"^(?!wip).+$", "feature-1", true},
    {"^.+(?<!-wip)$", "feature-wip", false},
    {"(?<=release-)\\d+", "release-7", true},
    {"^(?!.*(?:draft|wip)).*$", "my-draft", false},
    {"^FEATURE-", "feature-1", false},
    {"(?i)^FEATURE-", "feature-1", true},
    {"^(?i:MASTER)$", "master", true},
    {"^\\Qa.b\\E$", "a.b", true},
    {"^\\Qa.b\\E$", "axb", false},
    {"(?x) ^ v \\d $ # a comment", "v1", true},
    # A hyphen in brackets
    {"^[\\w-]+$", "feature-1", true},
    {"^[\\w.-]+$", "feature-1.x", true},
    {"^[\\w\\-.]+$", "feature-1.x", true},
    {"^[a-zA-Z0-9-_]+$", "Feature-1_x", true},
    {"^[a-z0-9-.]+$", "feature-1.x", true},
    {"^[a-z-0-9]+$", "feature-1", true},
    # A hyphen after a class is a hyphen, not a range
    {"^[\\w-.]+$", "feature-1.x", true},
    {"^[\\w-.]+$", "feature/1.x", false},
    {"^[\\w-\\/]+$", "feature/x-1", true},
    {"^[\\w-/]+$", "feature/x-1", true},
    {"^[\\w-\\.]+$", "v1.2-x", true},
    {"^feature\\/[\\w-_]+$", "feature/x-1_a", true},
    {"^feature\\/[\\w-_]+$", "feature/x.1", false},
    {"^[\\w\\d-_]+$", "x-1_a", true},
    {"^[a-z\\d-.]+$", "x-1.a", true},
    {"^[\\d-.]+$", "1-2.3", true},
    {"^[\\d-.]+$", "1-2/3", false},
    {"^[^\\s-_]+$", "a-b", false},
    {"^[^\\s-_]+$", "a.b", true},
    {"^[[:alnum:]-_]+$", "x-1_a", true},
    {"^[\\w-.]+\\/[\\d-_]+$", "a-b.c/1-2_3", true},
    # Characters that don't need a backslash, and letters that have no meaning with one
    {"^feature\\_x\\-1$", "feature_x-1", true},
    {"^user\\@home\\/\\#1$", "user@home/#1", true},
    {"^\\main$", "main", true},
    {"^\\quick-\\yes$", "quick-yes", true},
    {"^[\\i\\-]+$", "i-i", true},
    {"^feature/x$", "feature/x", true},
    # Braces that aren't a repetition are text
    {"^sprint-{x}$", "sprint-{x}", true},
    {"^sprint-\\d{,3}$", "sprint-12", false},
    {"^sprint-\\d{,3}$", "sprint-1{,3}", true},
    {"^sprint-\\d{1, 3}$", "sprint-12", false},
    {"^sprint-\\d{ 2 }$", "sprint-12", false},
    {"^sprint-\\d{0,3}$", "sprint-12", true},
    {"^sprint-\\d{2,}$", "sprint-12", true},
    {"^sprint-\\{,3}$", "sprint-{,3}", true},
    {"^\\Qsprint-{,3}\\E$", "sprint-{,3}", true},
    {"^[{,3}]+$", "{3}", true},
    {"^\\Q[\\w-.]\\E$", "[\\w-.]", true},
    {"^\\$\\{[A-Z_]+\\}$", "${NAME}", true},
    # Named sets
    {"^[[:alnum:]]+$", "abc123", true},
    {"^[[:alpha:]_]+$", "abc_1", false},
    {"^[[:upper:]]{2}-\\d+$", "AB-12", true},
    {"^\\p{L}+$", "abc", true},
    {"^[[:^digit:]]+$", "abc1", false},
    {"^[[:word]+$", "[:row", true},
    {"^[[:word]+$", "a", false},
    # Values are compared byte by byte, not letter by letter
    {"^feature\\/.+$", "feature/été", true},
    {"^feature\\/\\S+$", "feature/日本", true},
    {"^été$", "été", true},
    {"^.$", "é", false},
    {"^..$", "é", true},
    {"^[a-z]+$", "été", false},
    {"^\\w+$", "été", false},
    {"^ÉTÉ$", "été", false},
    {"^(?i)ÉTÉ$", "été", false},
    {"^[^a-z]+$", "é", true},
    # Common formats
    {"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$", "a.b+c@example.com", true},
    {"^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$", "a.b@example", false},
    {"^https?:\\/\\/[^\\s\\/$.?#].[^\\s]*$", "https://example.com/x?y=1", true},
    {"^(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)(?:\\.(?!$)|$)){4}$", "10.0.0.255", true},
    {"^(?:(?:25[0-5]|2[0-4]\\d|1?\\d?\\d)(?:\\.(?!$)|$)){4}$", "10.0.0.256", false},
    {"^\\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\\d|3[01])$", "2026-12-24", true},
    {"^(0|[1-9]\\d*)\\.(0|[1-9]\\d*)\\.(0|[1-9]\\d*)(?:-([\\w-.]+))?$", "1.2.3-rc.1", true},
    {"^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", "44444444-4444-4444-8444-444444444441", true},
    {"^(true|false)$", "True", false},
    # Long values
    {"^feature\\/[\\w-]+$", @long_value, true},
    {"^feature\\/[\\w-]{1,100}$", @long_value, false}
  ]

  @refused [
    "(",
    ")",
    "[a",
    "[",
    "a**",
    "*",
    "+a",
    "?",
    "a{3,1}",
    "[z-a]",
    "(?<name>a)(?<name>b)",
    "(?<=a+)b",
    "\\",
    "\\2(a)",
    "(?P<n",
    "[[:nope:]]",
    "\\p{Nope}",
    "\\N{U+41}",
    "\\u0041",
    "\\L",
    "(?z)"
  ]

  for {{pattern, value, expected}, index} <- Enum.with_index(@patterns) do
    @tag pattern: pattern, value: value, expected: expected
    test "#{index}: #{pattern}", %{pattern: pattern, value: value, expected: expected} do
      assert run(pattern, value) == expected
      assert save(pattern, value) == expected
      assert %{valid?: true, errors: []} = parameter(pattern, "")
    end
  end

  for {pattern, index} <- Enum.with_index(@refused) do
    @tag pattern: pattern
    test "refused #{index}: #{pattern}", %{pattern: pattern} do
      assert parameter(pattern, "").errors == [regex_pattern: {"is not a valid regex", []}]
      assert parameter(pattern, "a").errors == [regex_pattern: {"is not a valid regex", []}]

      assert run(pattern, "a") ==
               "Parameter 'P' value could not be validated against regex_pattern."
    end
  end

  test "the pattern is saved as it was written" do
    for pattern <- ["^[\\w-.]+$", "^\\d{,3}$", "^\\main$"] do
      assert %{valid?: true, changes: %{regex_pattern: ^pattern}} = parameter(pattern, "")
    end
  end

  test "a value that has the wrong format, a default value and a sent one" do
    assert run("^\\d+$", "x") == false
    assert merge("^\\d+$", "x", []) == {:error, {:INVALID_ARGUMENT, default_message()}}
  end

  test "the longest pattern and the longest value" do
    longest_pattern = "^[a-z]+" <> String.duplicate("a", 504) <> "$"
    longest_value = String.duplicate("a", 4_096)

    assert byte_size(longest_pattern) == 512
    assert run(longest_pattern, longest_value) == true
    assert save(longest_pattern, longest_value) == true

    assert parameter(longest_pattern <> "$", "").errors == [
             regex_pattern: {"is too long (max 512 bytes)", []}
           ]

    assert run(longest_pattern <> "$", "a") ==
             "Parameter 'P' value could not be validated against regex_pattern."

    assert run(".", longest_value <> "a") ==
             "Parameter 'P' value exceeds maximum length of 4096 bytes."

    assert parameter(".", longest_value <> "a").errors == [
             default_value: {"is too long (max 4096 bytes)", []}
           ]
  end

  test "the longest pattern can need repairs in many places" do
    pattern = "^" <> String.duplicate("[\\w-.]?", 73)

    assert byte_size(pattern) == 512
    assert run(pattern, "a-b.c") == true
    assert save(pattern, "a-b.c") == true
  end

  test "a pattern that takes too many steps doesn't match, and gives up soon" do
    for {pattern, value} <- [
          {"^(a+)+$", String.duplicate("a", 40) <> "!"},
          {"^(a+)+$", String.duplicate("a", 4_095) <> "!"},
          {"^(([a-z])+.)+[A-Z]([a-z])+$", String.duplicate("a", 4_096)},
          {"^" <> String.duplicate("(a*)*", 102) <> "$", String.duplicate("a", 4_095) <> "!"},
          {"(x+x+)+y", String.duplicate("x", 4_096)}
        ] do
      assert {microseconds, false} = :timer.tc(fn -> run(pattern, value) end)
      assert microseconds < 5_000_000
      assert save(pattern, value) == false
    end
  end

  # On a manual run
  defp run(pattern, value) do
    case merge(pattern, "", [%{name: "P", value: value}]) do
      {:ok, [%{name: "P", value: ^value}]} ->
        true

      {:error, {:INVALID_ARGUMENT, "Parameter 'P' value does not match required format."}} ->
        false

      {:error, {:INVALID_ARGUMENT, message}} ->
        message
    end
  end

  # On a save, for the default value
  defp save(pattern, value) do
    case parameter(pattern, value) do
      %{valid?: true, errors: []} -> true
      %{errors: [default_value: {"does not match regex_pattern", []}]} -> false
    end
  end

  defp merge(pattern, default_value, values) do
    RunNowImpl.merge_values(
      [
        %PeriodicsParam{
          name: "P",
          required: true,
          default_value: default_value,
          regex_pattern: pattern,
          validate_input_format: true
        }
      ],
      values,
      "periodic"
    )
  end

  defp parameter(pattern, default_value) do
    PeriodicsParam.changeset(%PeriodicsParam{}, %{
      name: "P",
      required: true,
      default_value: default_value,
      regex_pattern: pattern,
      validate_input_format: true
    })
  end

  defp default_message,
    do:
      "Parameter 'P' default value does not match required format; provide an explicit value or fix the default."
end
