defmodule Ppl.PplBlocks.STMHandler.WaitingState.RefPatternsTest do
  @moduledoc """
  Patterns in conditions decide which blocks run for a branch, tag or pull request, so every
  pattern has to keep the meaning it has.
  """
  use ExUnit.Case, async: true

  alias Ppl.DefinitionReviser.WhenValidator
  alias Ppl.PplBlocks.STMHandler.WaitingState

  @long_name "feature/" <> String.duplicate("long-name-", 20)

  @patterns [
    # Matching anywhere in the name, and anchors
    {"", "feature/x", true},
    {".*", "feature/x", true},
    {"master", "not-master-2", true},
    {"^master$", "not-master-2", false},
    {"^master$", "master", true},
    {"^release-.*", "pre-release-1", false},
    {"\\Av1\\z", "v1", true},
    {"^v1$", "v1\n", true},
    {"/master/", "master", false},
    {"/feature/.*", "x/feature/x", true},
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
    {"^sprint-\\{,3}$", "sprint-{,3}", true},
    {"^\\Qsprint-{,3}\\E$", "sprint-{,3}", true},
    {"^[{,3}]+$", "{3}", true},
    {"^\\Q[\\w-.]\\E$", "[\\w-.]", true},
    # Named sets
    {"^[[:alnum:]]+$", "abc123", true},
    {"^[[:alpha:]_]+$", "abc_1", false},
    {"^[[:upper:]]{2}-\\d+$", "AB-12", true},
    {"^\\p{L}+$", "abc", true},
    {"^[[:^digit:]]+$", "abc1", false},
    # Names are compared byte by byte, not letter by letter
    {"^feature\\/.+$", "feature/été", true},
    {"^feature\\/\\S+$", "feature/日本", true},
    {"^été$", "été", true},
    {"^.$", "é", false},
    {"^..$", "é", true},
    {"^[a-z]+$", "été", false},
    {"^\\w+$", "été", false},
    {"^ÉTÉ$", "été", false},
    {"^[^a-z]+$", "é", true},
    # The bytes of a letter that isn't ASCII are letters or not by the Latin-1 table
    {"^\\w+$", "tête", true},
    {"^\\w+$", "к", true},
    {"^\\w+$", "ветка", false},
    {"^\\w{4}$", "êê", true},
    {"^(\\w+)-\\1$", "ê-ê", true},
    {"^[\\w-.]+$", "tête-1.x", true},
    {"^[\\w-.]+$", "été-1.x", false},
    {"^\\W+$", "к", false},
    {"^\\W+$", "é", false},
    {"^\\W+$", "--", true},
    {"^feature\\/\\W+$", "feature/日本", false},
    {"^feature\\/[^\\w]+$", "feature/к", false},
    {"^[^\\W_]+$", "tête", true},
    {"\\bdev\\b", "êdev", false},
    {"\\bdev\\b", "édev", true},
    {"\\Bdev", "êdev", true},
    {"^(?!.*\\bwip\\b).+$", "êwip", true},
    {"^(?!.*\\bwip\\b).+$", "é-wip", false},
    {"(?<!\\w)dev(?!\\w)", "êdev", false},
    {"^(?!\\w)", "ê", false},
    {"^[\\Q\\w\\E]+$", "wê", false},
    {"^[[:alpha:]]+$", "tête", true},
    {"^[[:alpha:]]+$", "été", false},
    {"^[[:^alpha:]]+$", "к", false},
    {"^[[:alnum:]-_]+$", "tête_1-2", true},
    {"^[[:lower:]]+$", "êê", false},
    {"(?i)^[[:upper:]]+$", "tête", true},
    {"^[[:print:]]+$", "日本", false},
    {"^[[:print:]]+$", "é", true},
    {"^[[:ascii:]]+$", "日本", true},
    {"^\\p{L}+$", "tête", true},
    # Long names
    {"^feature\\/[\\w-]+$", @long_name, true},
    {"^feature\\/[\\w-]{1,100}$", @long_name, false}
  ]

  @invalid ["[a", "a)", "(a", "*", "a**b(", "[z-a]", "(?<n", "\\", "(?z)a", "a{65536}", "\\1"]

  # Takes more steps than the engine allows
  @runaway "^(([a-z])+.)+[A-Z]([a-z])+$"
  @runaway_name String.duplicate("a", 40)

  for {{pattern, name, expected}, index} <- Enum.with_index(@patterns) do
    @tag pattern: pattern, name: name, expected: expected
    test "pattern #{index}: #{inspect(pattern)}", %{pattern: pattern, name: name} = ctx do
      assert filter_matches?(pattern, name) == ctx.expected

      # Conditions have their own rules for text that isn't ASCII and for empty text
      if pattern != "" and List.ascii_printable?(String.to_charlist(pattern)) do
        for type <- ["branch", "tag", "pr"] do
          keyword = if type == "pr", do: "pull_request", else: type
          assert condition("#{keyword} =~ '#{pattern}'", name, type) == {:ok, ctx.expected}
          assert condition("#{keyword} !~ '#{pattern}'", name, type) == {:ok, not ctx.expected}
        end

        assert {:ok, _definition} = validate("branch =~ '#{pattern}'")
      end
    end
  end

  test "a pattern that isn't valid is found before the pipeline starts" do
    for pattern <- @invalid do
      for condition <- ["branch =~ '#{pattern}'", "true or tag !~ '#{pattern}'"] do
        assert {:error, {:malformed, message}} = validate(condition)

        assert message =~
                 ~r"^Invalid 'when' condition on path '#/run/when': Invalid regular expression: .+\.$"

        assert_raise Regex.CompileError, fn -> condition(condition, "master") end
        assert_raise Regex.CompileError, fn -> condition(condition, "") end
      end

      assert_raise Regex.CompileError, fn -> filter_matches?(pattern, "master") end
    end
  end

  test "an empty name doesn't match in a condition, but it does in a filter" do
    assert condition("branch =~ '.*'", "") == {:ok, false}
    assert condition("branch !~ '.*'", "") == {:ok, true}
    assert filter_matches?(".*", "")
  end

  test "a pattern that takes too many steps is no match" do
    assert {:ok, _definition} = validate("branch =~ '#{@runaway}'")

    for {condition, answer} <- [
          {"branch =~ '#{@runaway}'", false},
          {"branch !~ '#{@runaway}'", true},
          {"branch =~ '#{@runaway}' or branch =~ '^a+$'", true},
          {"branch !~ '#{@runaway}' and tag =~ 'x'", false}
        ] do
      assert condition(condition, @runaway_name) == {:ok, answer}
    end

    refute filter_matches?(@runaway, @runaway_name)
    assert filter_matches?(@runaway, "aaXaa")
  end

  defp validate(condition), do: WhenValidator.validate(%{"run" => %{"when" => condition}})

  defp condition(condition, name, type \\ "branch") do
    args = %{"git_ref_type" => type}
    skip = WaitingState.skip_block?(%{"skip" => %{"when" => condition}}, name, args)

    assert WaitingState.run_block?(%{"run" => %{"when" => condition}}, name, args) == skip
    skip
  end

  defp filter_matches?(pattern, name) do
    filters = [%{"label_pattern" => pattern, "action" => "skip"}]
    {:ok, skip?} = WaitingState.skip_block?(%{"filters" => filters}, name, %{})
    skip?
  end
end
