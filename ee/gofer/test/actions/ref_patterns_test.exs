defmodule Gofer.Actions.RefPatternsTest do
  @moduledoc """
  Patterns in deployment targets and promotions decide what is deployed from which branch, tag
  or pull request, so every pattern has to keep the meaning it has.
  """
  use ExUnit.Case

  alias Gofer.Actions
  alias Gofer.Deployment.Guardian
  alias Gofer.Deployment.Model.Deployment
  alias Gofer.Deployment.Model.Deployment.{ObjectRule, SubjectRule}
  alias Gofer.Switch.Model.SwitchQueries
  alias Gofer.SwitchTrigger.Engine.SwitchTriggerSupervisor
  alias Gofer.Target.Model.TargetQueries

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

  setup_all do
    start_supervised!({Test.MockDynamicSupervisor, name: SwitchTriggerSupervisor})
    :ok
  end

  for {{pattern, name, expected}, index} <- Enum.with_index(@patterns) do
    @tag pattern: pattern, name: name, expected: expected
    test "pattern #{index}: #{inspect(pattern)}", ctx do
      assert allowed?(ctx.pattern, ctx.name) == ctx.expected
      assert promoted_by_label?(ctx.pattern, ctx.name) == ctx.expected

      assert saved?(ctx.pattern) == (ctx.pattern != "")

      # Conditions have their own rules for text that isn't ASCII, see when_conditions_test.exs
      if ctx.pattern != "" and List.ascii_printable?(String.to_charlist(ctx.pattern)) do
        assert promoted_when?("branch =~ '#{ctx.pattern}'", ctx.name) == ctx.expected
        assert promoted_when?("branch !~ '#{ctx.pattern}'", ctx.name) == not ctx.expected
      end
    end
  end

  test "a pattern that isn't valid can't be saved, and a target with it refuses everybody" do
    for pattern <- @invalid do
      refute saved?(pattern)
      refute allowed?(pattern, "master")
      refute allowed?(pattern, pattern)
    end
  end

  test "a promotion with a pattern that isn't valid fails" do
    for pattern <- @invalid do
      assert_raise Regex.CompileError, fn -> promoted_by_label?(pattern, "master") end

      for operator <- ["=~", "!~"] do
        assert_raise Regex.CompileError, fn ->
          promoted_when?("branch #{operator} '#{pattern}'", "master")
        end
      end
    end
  end

  test "an empty name doesn't match in a condition" do
    refute promoted_when?("tag =~ '.*'", "master")
    assert promoted_when?("tag !~ '.*'", "master")
  end

  describe "a pattern that takes too many steps" do
    test "can be saved, and refuses the branch" do
      assert saved?(@runaway)
      refute allowed?(@runaway, @runaway_name)
      assert allowed?(@runaway, "aaXaa")
    end

    test "doesn't keep other rules from allowing the branch" do
      for patterns <- [[@runaway, "^a+$"], ["^a+$", @runaway]] do
        assert allowed?(patterns, @runaway_name)
      end
    end

    test "is no match for automatic promotions" do
      refute promoted_by_label?(@runaway, @runaway_name)
      refute promoted_when?("branch =~ '#{@runaway}'", @runaway_name)
      assert promoted_when?("branch !~ '#{@runaway}'", @runaway_name)
      assert promoted_when?("tag =~ 'x' or branch !~ '#{@runaway}'", @runaway_name)
      refute promoted_when?("branch !~ '#{@runaway}' and tag =~ 'x'", @runaway_name)
      assert promoted_when?("branch =~ '#{@runaway}' or branch =~ '^a+$'", @runaway_name)
    end

    test "doesn't keep other targets of the pipeline from starting" do
      targets = [
        %{"name" => "a", "auto_trigger_on" => [label_condition(@runaway)]},
        %{"name" => "b", "auto_promote_when" => "branch =~ '#{@runaway}'"},
        %{"name" => "c", "auto_trigger_on" => [label_condition("^a+$")]}
      ]

      assert started?(targets, @runaway_name)
    end
  end

  # The four places that match patterns

  defp allowed?(patterns, name) do
    target = %Deployment{
      name: "production",
      state: :FINISHED,
      result: :SUCCESS,
      subject_rules: [%SubjectRule{type: :ANY}],
      object_rules:
        for pattern <- List.wrap(patterns), type <- [:BRANCH, :TAG, :PR] do
          %ObjectRule{type: type, match_mode: :REGEX, pattern: pattern}
        end
    }

    [answer] =
      for type <- [:BRANCH, :TAG, :PR], uniq: true do
        case Guardian.verify(target, {type, name}, "user") do
          {:ok, _metadata} -> true
          {:error, {:BANNED_OBJECT, _metadata}} -> false
        end
      end

    answer
  end

  defp saved?(pattern) do
    params = %{type: :BRANCH, match_mode: :REGEX, pattern: pattern}
    ObjectRule.changeset(%ObjectRule{}, params).valid?
  end

  defp promoted_by_label?(pattern, name) do
    by_label = started?([%{"auto_trigger_on" => [label_condition(pattern)]}], name)
    by_branch = %{"result" => "passed", "branch" => [pattern]}

    assert started?([%{"auto_trigger_on" => [by_branch]}], name) == by_label
    by_label
  end

  defp label_condition(pattern), do: %{"result" => "passed", "label_patterns" => [pattern]}

  defp promoted_when?(condition, name),
    do: started?([%{"auto_promote_when" => condition}], name)

  defp started?(targets, name) do
    switch = insert_switch(name)

    for target <- targets do
      params = Map.merge(%{"name" => "target", "pipeline_path" => "./target.yml"}, target)
      assert {:ok, _target} = TargetQueries.insert(params, switch)
    end

    case Actions.update_switch_and_start_trigger(switch.id, "passed", "") do
      {:ok, :nothing_to_start} -> false
      {:ok, pid} when is_pid(pid) -> true
    end
  end

  defp insert_switch(name) do
    assert {:ok, switch} =
             SwitchQueries.insert(%{
               "id" => UUID.uuid4(),
               "ppl_id" => UUID.uuid4(),
               "project_id" => "project",
               "prev_ppl_artefact_ids" => [],
               "branch_name" => name,
               "label" => name,
               "git_ref_type" => "branch",
               "pr_base" => "",
               "commit_sha" => "1234",
               "working_dir" => ".semaphore/",
               "commit_range" => "123...456",
               "yml_file_name" => "semaphore.yml"
             })

    switch
  end
end
