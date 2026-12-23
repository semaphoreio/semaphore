defmodule HooksProcessor.Hooks.Processing.RefPatternsTest do
  @moduledoc """
  Patterns in the project settings decide which branches, tags and pull requests are built, so
  every pattern has to keep the meaning it has.
  """

  use ExUnit.Case, async: true

  import HooksProcessor.Hooks.Processing.Utils, only: [whitelisted?: 3]

  @long_name "feature/" <> String.duplicate("long-name-", 25)

  @patterns [
    # Without slashes on both sides it is a name, not a pattern
    {"master", "master", true},
    {"master", "master-2", false},
    {"v1.*", "v1.0", false},
    {"/master", "master", false},
    {"master/", "master/", true},
    {"/", "master", true},
    {"//", "master", true},
    # Anchors, and matching anywhere in the name
    {"/.*/", "feature/x", true},
    {"/.*/", "", true},
    {"/.+/", "", false},
    {"/master/", "not-master-2", true},
    {"/^master$/", "not-master-2", false},
    {"/^master$/", "master", true},
    {"/^release-.*/", "pre-release-1", false},
    {"/\\Av1\\z/", "v1", true},
    {"/^v1$/", "v1\n", true},
    # Alternation, repetition and groups
    {"/^(master|develop)$/", "develop", true},
    {"/^(master|develop)$/", "development", false},
    {"/^master|develop$/", "master-2", true},
    {"/^(?:feature|fix)\\/.+$/", "fix/42", true},
    {"/^v\\d+\\.\\d+\\.\\d+$/", "v1.20.5", true},
    {"/^v\\d+\\.\\d+\\.\\d+$/", "v1.20.5-rc.1", false},
    {"/^v\\d{1,3}$/", "v1000", false},
    {"/^v\\d{2,}$/", "v1000", true},
    {"/^(\\w+)-\\1$/", "a1-a1", true},
    {"/^(\\w+)-\\1$/", "a1-a2", false},
    # Looking around, and options inside of the pattern
    {"/^(?!wip).+$/", "wip-1", false},
    {"/^(?!wip).+$/", "feature-1", true},
    {"/^.+(?<!-wip)$/", "feature-wip", false},
    {"/(?<=release-)\\d+/", "release-7", true},
    {"/^(?!.*(?:draft|wip)).*$/", "my-draft", false},
    {"/^FEATURE-/", "feature-1", false},
    {"/(?i)^FEATURE-/", "feature-1", true},
    {"/^(?i:MASTER)$/", "master", true},
    {"/^\\Qa.b\\E$/", "a.b", true},
    {"/^\\Qa.b\\E$/", "axb", false},
    # A hyphen in brackets
    {"/^[\\w-]+$/", "feature-1", true},
    {"/^[\\w.-]+$/", "feature-1.x", true},
    {"/^[\\w\\-.]+$/", "feature-1.x", true},
    {"/^[a-zA-Z0-9-_]+$/", "Feature-1_x", true},
    {"/^[a-z0-9-.]+$/", "feature-1.x", true},
    {"/^[a-z-0-9]+$/", "feature-1", true},
    # A hyphen after a class is a hyphen, not a range
    {"/^[\\w-.]+$/", "feature-1.x", true},
    {"/^[\\w-.]+$/", "feature/1.x", false},
    {"/^[\\w-\\/]+$/", "feature/x-1", true},
    {"/^[\\w-/]+$/", "feature/x-1", true},
    {"/^[\\w-\\.]+$/", "v1.2-x", true},
    {"/^feature\\/[\\w-_]+$/", "feature/x-1_a", true},
    {"/^feature\\/[\\w-_]+$/", "feature/x.1", false},
    {"/^[\\w\\d-_]+$/", "x-1_a", true},
    {"/^[a-z\\d-.]+$/", "x-1.a", true},
    {"/^[\\d-.]+$/", "1-2.3", true},
    {"/^[\\d-.]+$/", "1-2/3", false},
    {"/^[^\\s-_]+$/", "a-b", false},
    {"/^[^\\s-_]+$/", "a.b", true},
    {"/^[[:alnum:]-_]+$/", "x-1_a", true},
    {"/^[\\w-.]+\\/[\\d-_]+$/", "a-b.c/1-2_3", true},
    # Characters that don't need a backslash, and letters that have no meaning with one
    {"/^feature\\_x\\-1$/", "feature_x-1", true},
    {"/^user\\@home\\/\\#1$/", "user@home/#1", true},
    {"/^\\main$/", "main", true},
    {"/^\\quick-\\yes$/", "quick-yes", true},
    {"/^[\\i\\-]+$/", "i-i", true},
    {"/^feature\\/x$/", "feature/x", true},
    {"/^feature/x$/", "feature/x", true},
    # Braces that aren't a repetition are text
    {"/^sprint-{x}$/", "sprint-{x}", true},
    {"/^sprint-\\d{,3}$/", "sprint-12", false},
    {"/^sprint-\\d{,3}$/", "sprint-1{,3}", true},
    {"/^sprint-\\d{1, 3}$/", "sprint-12", false},
    {"/^sprint-\\d{ 2 }$/", "sprint-12", false},
    {"/^sprint-\\d{0,3}$/", "sprint-12", true},
    {"/^sprint-\\d{2,}$/", "sprint-12", true},
    {"/^sprint-\\{,3}$/", "sprint-{,3}", true},
    {"/^\\Qsprint-{,3}\\E$/", "sprint-{,3}", true},
    {"/^[{,3}]+$/", "{3}", true},
    {"/^\\Q[\\w-.]\\E$/", "[\\w-.]", true},
    # Named sets
    {"/^[[:alnum:]]+$/", "abc123", true},
    {"/^[[:alpha:]_]+$/", "abc_1", false},
    {"/^[[:upper:]]{2}-\\d+$/", "AB-12", true},
    {"/^\\p{L}+$/", "abc", true},
    {"/^[[:^digit:]]+$/", "abc1", false},
    # Names are compared byte by byte, not letter by letter
    {"/^feature\\/.+$/", "feature/été", true},
    {"/^feature\\/\\S+$/", "feature/日本", true},
    {"/^été$/", "été", true},
    {"/^.$/", "é", false},
    {"/^..$/", "é", true},
    {"/^[a-z]+$/", "été", false},
    {"/^\\w+$/", "été", false},
    {"/^ÉTÉ$/", "été", false},
    {"/^[^a-z]+$/", "é", true},
    # Long names
    {"/^feature\\/[\\w-]+$/", @long_name, true},
    {"/^feature\\/[\\w-]{1,100}$/", @long_name, false}
  ]

  for {{pattern, name, expected}, index} <- Enum.with_index(@patterns) do
    @tag pattern: pattern, name: name, expected: expected
    test "#{index}: #{pattern}", %{pattern: pattern, name: name, expected: expected} do
      assert whitelisted?(%{branches: [pattern]}, %{display_name: name}, :BRANCHES) == expected
      assert whitelisted?(%{tags: [pattern]}, %{display_name: name}, :TAGS) == expected
    end
  end

  test "one matching pattern is enough, in any place" do
    patterns = ["develop", "/^release-\\d+$/", "/^[\\w-.]+$/"]

    for list <- [patterns, Enum.reverse(patterns)] do
      assert whitelisted?(%{branches: list}, %{display_name: "develop"}, :BRANCHES)
      assert whitelisted?(%{branches: list}, %{display_name: "v1.2-x"}, :BRANCHES)
      refute whitelisted?(%{branches: list}, %{display_name: "feature/x"}, :BRANCHES)
    end
  end

  test "an empty list allows everything" do
    assert whitelisted?(%{branches: []}, %{display_name: "feature/été"}, :BRANCHES)
  end

  test "a pattern that takes too many steps doesn't match" do
    name = %{display_name: String.duplicate("a", 40)}

    refute whitelisted?(%{branches: ["/^(([a-z])+.)+[A-Z]([a-z])+$/"]}, name, :BRANCHES)
    assert whitelisted?(%{branches: ["/^(([a-z])+.)+[A-Z]([a-z])+$/", "/^a+$/"]}, name, :BRANCHES)
  end
end
