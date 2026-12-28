defmodule Ppl.WhenConditionsTest do
  @moduledoc """
  Conditions in pipeline files: how they are read and what they answer.
  """
  use ExUnit.Case, async: true

  alias Ppl.DefinitionReviser.WhenValidator
  alias Ppl.PplBlocks.STMHandler.WaitingState

  # On branch "master", in a promotion with result "passed" and no reason
  @conditions [
    # Keywords with each operator, on both sides
    {"branch = 'master'", {"=", {:keyword, "branch"}, "master"}, true},
    {"branch = 'develop'", {"=", {:keyword, "branch"}, "develop"}, false},
    {"branch != 'develop'", {"!=", {:keyword, "branch"}, "develop"}, true},
    {"branch != 'master'", {"!=", {:keyword, "branch"}, "master"}, false},
    {"branch =~ '^mas'", {"=~", {:keyword, "branch"}, "^mas"}, true},
    {"branch =~ '^aster'", {"=~", {:keyword, "branch"}, "^aster"}, false},
    {"branch !~ '^mas'", {"!~", {:keyword, "branch"}, "^mas"}, false},
    {"'master' = branch", {"=", "master", {:keyword, "branch"}}, true},
    {"'develop' != branch", {"!=", "develop", {:keyword, "branch"}}, true},
    # The pattern is always on the right, also if that is the name of the branch
    {"'my-master-1' =~ branch", {"=~", "my-master-1", {:keyword, "branch"}}, true},
    {"'aster' =~ branch", {"=~", "aster", {:keyword, "branch"}}, false},
    {"'my-master-1' !~ branch", {"!~", "my-master-1", {:keyword, "branch"}}, false},
    {"BRANCH = 'master'", {"=", {:keyword, "branch"}, "master"}, true},
    {"RESULT = 'failed'", {"=", {:keyword, "result"}, "failed"}, false},
    {"branch =~ 'true'", {"=~", {:keyword, "branch"}, "true"}, false},
    {"branch !~ 'false'", {"!~", {:keyword, "branch"}, "false"}, true},
    # A value that isn't set never matches a pattern
    {"tag = 'v1'", {"=", {:keyword, "tag"}, "v1"}, false},
    {"tag =~ '.*'", {"=~", {:keyword, "tag"}, ".*"}, false},
    {"tag !~ '.*'", {"!~", {:keyword, "tag"}, ".*"}, true},
    {"pull_request =~ '.*'", {"=~", {:keyword, "pull_request"}, ".*"}, false},
    {"PULL_REQUEST !~ '.*'", {"!~", {:keyword, "pull_request"}, ".*"}, true},
    {"result_reason =~ '.*'", {"=~", {:keyword, "result_reason"}, ".*"}, false},
    # "and" and "or" are read from left to right, none of them goes first
    {"branch = 'master' AND result = 'failed'",
     {"and", {"=", {:keyword, "branch"}, "master"}, {"=", {:keyword, "result"}, "failed"}},
     false},
    {"branch = 'develop' OR result = 'passed'",
     {"or", {"=", {:keyword, "branch"}, "develop"}, {"=", {:keyword, "result"}, "passed"}}, true},
    {"true or true and false", {"and", {"or", true, true}, false}, false},
    {"true or (true and false)", {"or", true, {"and", true, false}}, true},
    {"((branch = 'master'))", {"=", {:keyword, "branch"}, "master"}, true},
    {"  branch='master'   and  true ", {"and", {"=", {:keyword, "branch"}, "master"}, true},
     true},
    {"branch !~ 'x' or tag =~ 'y'",
     {"or", {"!~", {:keyword, "branch"}, "x"}, {"=~", {:keyword, "tag"}, "y"}}, true},
    {"branch =~ 'x' or (tag !~ 'y' and result =~ '^pass')",
     {"or", {"=~", {:keyword, "branch"}, "x"},
      {"and", {"!~", {:keyword, "tag"}, "y"}, {"=~", {:keyword, "result"}, "^pass"}}}, true},
    # Values alone
    {"true", true, true},
    {"FALSE", false, false},
    {"'text'", "text", true},
    {"'false'", "false", false},
    {"0", 0, true},
    {"-1", -1, false},
    {"[]", [], false},
    {"['a', 'b', 1, 2.5, true]", ["a", "b", 1, 2.5, true], true},
    {"{}", %{}, false},
    {"{a: 'x', b_c-d: ['y'], e: {f: true}}", %{a: "x", "b_c-d": ["y"], e: %{f: true}}, true},
    {"{a: 1, a: 2}", %{a: 2}, true},
    # Text is text, and what isn't ASCII is one byte
    {"branch = '\#{1}'", {"=", {:keyword, "branch"}, "\#{1}"}, false},
    {"branch =~ '\#{1+1}'", {"=~", {:keyword, "branch"}, "\#{1+1}"}, false},
    {"branch != 'été'", {"!=", {:keyword, "branch"}, <<233, "t", 233>>}, true}
  ]

  @errors [
    {"branch",
     "Syntax error on line 1. - Invalid or incomplete expression at the end of the line."},
    {"(branch = 'x'",
     "Syntax error on line 1. - Invalid or incomplete expression at the end of the line."},
    {"= 'master'", "Syntax error on line 1. - Invalid expression on the left of '=' operator."},
    {"branch == 'master'",
     "Syntax error on line 1. - Invalid expression on the left of '=' operator."},
    {"1 = 1", "Syntax error on line 1. - Invalid expression on the left of '=' operator."},
    {"branch and", "Syntax error on line 1. - Invalid expression on the left of 'and' operator."},
    {"branch = master", "Syntax error on line 1. - Invalid expression on the left of 'master'."},
    {"branch = 'x')", "Syntax error on line 1. - Invalid expression on the left of ')'."},
    {"branch = 1", "Syntax error on line 1. - Invalid expression on the left of '1'."},
    {"unknown('a') or true", "Function with name 'unknown' is not found."},
    {"result !~ '^\\i$'", "Missing value of keyword parameter 'result'."}
  ]

  @illegal %{
    "branch = ''" => ~S('\'\''),
    "'' = branch" => ~S('\'\''),
    "branch = \"master\"" => ~S('"'),
    "0.5" => ~S('.'),
    "branch = 'line" => ~S('\'line'),
    "été = 'x'" => ~S([233]),
    "branch = 'a' && true" => ~S('&'),
    "branch = 'a' \\ 'b'" => ~S('\\')
  }

  @undefined "function :erlang.get_stacktrace/0 is undefined or private"

  @raising %{
    "branch 'master'" => @undefined,
    "'a' = 'b'" => @undefined,
    "branch = 'it''s'" => @undefined,
    "[] or false" => ~s(expected a boolean on left-side of "or", got: []),
    "1 and true" => ~s(expected a boolean on left-side of "and", got: 1),
    "branch = 'ветка'" => "argument error"
  }

  for {{condition, tree, answer}, index} <- Enum.with_index(@conditions) do
    @tag condition: condition, tree: tree, answer: answer
    test "condition #{index}: #{condition}", ctx do
      assert parse(ctx.condition) == {:ok, ctx.tree}
      assert validate_promotion(ctx.condition) == :ok

      # The result of the pipeline is only known in promotions
      if inspect(ctx.tree) =~ ~s({:keyword, "result) do
        assert {:error, "Missing value of keyword parameter 'result" <> _} = run?(ctx.condition)
        assert {:error, {:malformed, message}} = validate_block(ctx.condition)
        assert message =~ "Missing value of keyword parameter 'result"
      else
        assert run?(ctx.condition) == {:ok, ctx.answer}
        assert validate_block(ctx.condition) == :ok
      end
    end
  end

  test "conditions that can't be read are errors" do
    for {condition, message} <- @errors do
      assert run?(condition) == {:error, message}

      expected = "Invalid 'when' condition on path '#/run/when': " <> message
      assert validate_block(condition) == {:error, {:malformed, expected}}
    end

    for {condition, characters} <- @illegal do
      message = "Lexical error on line 1. - Illegal characters: #{characters}."
      assert run?(condition) == {:error, message}

      expected = "Invalid 'when' condition on path '#/run/when': " <> message
      assert validate_block(condition) == {:error, {:malformed, expected}}
    end
  end

  test "some conditions that can't be read raise" do
    for {condition, text} <- @raising do
      assert catch_error(run?(condition))

      message = "Invalid 'when' condition on path '#/run/when': Invalid expression: #{text}."
      assert validate_block(condition) == {:error, {:malformed, message}}
    end
  end

  test "all keywords on a tag and on a pull request" do
    assert run?("tag = 'v1.5' and tag =~ '^v1' and branch !~ '.*'", "v1.5", "tag") == {:ok, true}
    assert run?("branch =~ 'v1' or pull_request =~ '.*'", "v1.5", "tag") == {:ok, false}

    assert run?("pull_request = '42' and pull_request =~ '^4'", "42", "pr") == {:ok, true}
    assert run?("branch = 'main' or tag =~ '.*'", "42", "pr") == {:ok, false}
  end

  test "functions aren't called when a pipeline is checked" do
    for condition <- [
          "change_in('/lib')",
          "change_in(['/a', '/b'], {on_tags: false, default_branch: 'main'})",
          "branch =~ '^a' and change_in('/lib') or true"
        ] do
      assert validate_block(condition) == :ok
      assert validate_promotion(condition) == :ok
    end

    assert {:error, {:malformed, message}} = validate_block("change_in()")

    assert message =~
             "Function 'change_in' accepts 1 or 2 parameter(s) and was provided with 0."
  end

  test "functions get their parameters and the arguments of the pipeline" do
    assert run?("change_in('/lib/', {on_tags: true})", "v1", "tag") == {:ok, true}
    assert run?("change_in('/lib/', {on_tags: false})", "v1", "tag") == {:ok, false}
    assert run?("tag =~ '^v' and change_in('/lib/')", "v1", "tag") == {:ok, true}

    assert run?("change_in(1)") ==
             {:error,
              {:malformed,
               "Function 'change_in' returned error: First parameter is invalid, " <>
                 "expected string or list of strings, received: '1'."}}
  end

  defp parse(condition) do
    {:ok, tokens} = When.Lexer.tokenize(condition)
    When.Parser.parse(tokens)
  end

  defp run?(condition, label \\ "master", type \\ "branch") do
    args = %{
      "git_ref_type" => type,
      "working_dir" => ".semaphore",
      "commit_sha" => "1234",
      "project_id" => "project",
      "commit_range" => "1...2",
      "file_name" => "semaphore.yml",
      "branch_name" => label
    }

    WaitingState.run_block?(%{"run" => %{"when" => condition}}, label, args)
  end

  defp validate_block(condition), do: validate(%{"run" => %{"when" => condition}})

  defp validate_promotion(condition),
    do: validate(%{"promotions" => [%{"auto_promote" => %{"when" => condition}}]})

  defp validate(definition) do
    with {:ok, ^definition} <- WhenValidator.validate(definition), do: :ok
  end
end
