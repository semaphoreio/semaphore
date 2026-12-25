defmodule Gofer.Actions.WhenConditionsTest do
  @moduledoc """
  Conditions for automatic promotions: how they are read, what they answer, and what change_in
  asks for.
  """
  use ExUnit.Case

  alias Gofer.Actions
  alias Gofer.Switch.Model.SwitchQueries
  alias Gofer.SwitchTrigger.Engine.SwitchTriggerSupervisor
  alias Gofer.Target.Model.TargetQueries
  alias InternalApi.Repository.{GetChangedFilePathsResponse, ListResponse, Repository}

  @grpc_port 50061

  # On branch "master", with result "passed" and no reason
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
    {"[] or false", {"or", [], false}, false},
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
    {"unknown('a') or true", "Function with name 'unknown' is not found."}
  ]

  @illegal [
    "branch = ''",
    "'' = branch",
    "branch = \"master\"",
    "0.5",
    "branch = 'line",
    "été = 'x'"
  ]

  @raising ["branch 'master'", "'a' = 'b'", "branch = 'it''s'", "branch = 'ветка'"]

  setup_all do
    start_supervised!({Test.MockDynamicSupervisor, name: SwitchTriggerSupervisor})
    GRPC.Server.start([RepoHubMock], @grpc_port)
    System.put_env("REPOHUB_GRPC_URL", "localhost:#{@grpc_port}")

    on_exit(fn -> GRPC.Server.stop([RepoHubMock]) end)
  end

  for {{condition, tree, answer}, index} <- Enum.with_index(@conditions) do
    @tag condition: condition, tree: tree, answer: answer
    test "condition #{index}: #{condition}", ctx do
      assert When.ast(ctx.condition) == {:ok, ctx.tree}
      assert start?(ctx.condition) == {:ok, ctx.answer}
    end
  end

  test "conditions that can't be read are errors" do
    for {condition, message} <- @errors do
      assert start?(condition) == {:error, message}
    end

    for condition <- @illegal do
      assert {:error, "Lexical error on line 1. - Illegal characters: " <> _} = start?(condition)
    end
  end

  test "some conditions that can't be read raise" do
    for condition <- @raising do
      assert catch_error(start?(condition))
    end
  end

  test "all keywords on a tag and on a pull request" do
    tag = %{"git_ref_type" => "tag", "label" => "v1.5", "branch_name" => "refs/tags/v1.5"}
    assert start?("tag = 'v1.5' and tag =~ '^v1' and branch !~ '.*'", tag) == {:ok, true}
    assert start?("branch =~ 'v1' or pull_request =~ '.*'", tag) == {:ok, false}

    pull_request = %{"git_ref_type" => "pr", "label" => "42", "branch_name" => "main"}
    assert start?("pull_request = '42' and pull_request =~ '^4'", pull_request) == {:ok, true}
    assert start?("branch = 'main' or tag =~ '.*'", pull_request) == {:ok, false}
  end

  describe "change_in" do
    @push {{:commit_sha, "123"}, {:commit_sha, "456"}, :HEAD_TO_MERGE_BASE}
    @to_master {{:reference, "refs/heads/master"}, {:commit_sha, "1234"}, :HEAD_TO_MERGE_BASE}

    test "asks for the commits of the push on the default branch" do
      assert_change_in("change_in('/lib/')", %{}, ["lib/a.ex"], @push, true)
      assert_change_in("change_in('/lib/')", %{}, ["test/lib/a.ex"], @push, false)
      assert_change_in("change_in('/lib/')", %{}, [], @push, false)
      assert_change_in("change_in(['/docs/', '/lib/'])", %{}, ["lib/a.ex"], @push, true)
    end

    test "asks for all commits since the default branch on others" do
      dev = %{"branch_name" => "dev", "label" => "dev"}
      assert_change_in("change_in('/lib/')", dev, ["lib/a.ex"], @to_master, true)

      develop = {{:reference, "refs/heads/dev"}, {:commit_sha, "1234"}, :HEAD_TO_MERGE_BASE}

      assert_change_in(
        "change_in('/lib/', {default_branch: 'dev'})",
        %{dev | "label" => "x"},
        ["lib/a.ex"],
        develop,
        true
      )

      assert_change_in("change_in('/lib/', {default_branch: 'dev'})", dev, [], @push, false)
    end

    test "asks for all commits since the target branch on pull requests" do
      pull_request = %{
        "git_ref_type" => "pr",
        "label" => "42",
        "pr_base" => "release",
        "pr_sha" => "9876"
      }

      range = {{:reference, "refs/heads/release"}, {:commit_sha, "9876"}, :HEAD_TO_MERGE_BASE}
      assert_change_in("change_in('/lib/')", pull_request, ["lib/a.ex"], range, true)
    end

    test "takes other ranges" do
      dev = %{"branch_name" => "dev", "label" => "dev"}

      for {range, expected} <- [
            {"a..b", {{:reference, "refs/heads/a"}, {:reference, "refs/heads/b"}, :HEAD_TO_HEAD}},
            {"a...$SEMAPHORE_GIT_SHA",
             {{:reference, "refs/heads/a"}, {:commit_sha, "1234"}, :HEAD_TO_MERGE_BASE}},
            {"$SEMAPHORE_MERGE_BASE..b",
             {{:reference, "refs/heads/master"}, {:reference, "refs/heads/b"}, :HEAD_TO_HEAD}},
            {"$SEMAPHORE_GIT_COMMIT_RANGE", @push}
          ] do
        assert_change_in(
          "change_in('/x', {branch_range: '#{range}'})",
          dev,
          ["x"],
          expected,
          true
        )

        assert_change_in("change_in('/x', {default_range: '#{range}'})", %{}, [], expected, false)
      end
    end

    test "goes from the folder of the pipeline file" do
      assert_change_in("change_in('../lib')", %{}, ["lib/a.ex"], @push, true)
      assert_change_in("change_in('scripts')", %{}, [".semaphore/scripts/a"], @push, true)
      assert_change_in("change_in('scripts')", %{}, ["scripts/a"], @push, false)
    end

    test "raises for paths that aren't ASCII, after it has asked" do
      expect_change_in(["été"])
      assert catch_error(start?("change_in('/été')"))
      assert_received {:range, _request}
    end

    test "can follow the pipeline file" do
      yml = [".semaphore/semaphore.yml"]
      assert_change_in("change_in('/x', {pipeline_file: 'track'})", %{}, yml, @push, true)
      assert_change_in("change_in('/x', {pipeline_file: 'ignore'})", %{}, yml, @push, false)
    end

    test "is true on tags, unless told otherwise" do
      tag = %{"git_ref_type" => "tag", "label" => "v1.5"}
      assert start?("change_in('/lib/')", tag) == {:ok, true}
      assert start?("change_in('/lib/', {on_tags: true})", tag) == {:ok, true}
      assert start?("change_in('/lib/', {on_tags: false})", tag) == {:ok, false}
    end

    test "is part of a longer condition" do
      condition = "branch =~ '^mas' and change_in('/lib/') and tag !~ 'v'"
      assert_change_in(condition, %{}, ["lib/a.ex"], @push, true)
      assert_change_in("change_in('/lib/') = true", %{}, ["lib/a.ex"], @push, true)
      assert_change_in("change_in('/lib/') != (branch =~ 'x')", %{}, ["lib/a"], @push, true)
    end

    test "with wrong parameters is an error" do
      for {condition, message} <- [
            {"change_in()",
             "Function 'change_in' accepts 1 or 2 parameter(s) and was provided with 0."},
            {"change_in(1)",
             "Function 'change_in' returned error: First parameter is invalid, " <>
               "expected string or list of strings, received: 1"},
            {"change_in('/a', 1)",
             "Function 'change_in' returned error: Second parameter is invalid, " <>
               "expected a map, received: 1"}
          ] do
        assert start?(condition) == {:error, message}
      end
    end
  end

  defp assert_change_in(condition, switch, changed, {base, head, type}, answer) do
    expect_change_in(changed)
    assert start?(condition, switch) == {:ok, answer}
    assert_received {:project, "project"}
    assert_received {:range, request}

    assert request.repository_id == "repository"
    assert request.comparison_type == type
    assert revision(request.base_rev) == base
    assert revision(request.head_rev) == head
    GrpcMock.verify!(RepoHubMock)
  end

  defp expect_change_in(changed) do
    test_pid = self()

    RepoHubMock
    |> GrpcMock.expect(:list, fn request, _stream ->
      send(test_pid, {:project, request.project_id})
      %ListResponse{repositories: [%Repository{id: "repository"}]}
    end)
    |> GrpcMock.expect(:get_changed_file_paths, fn request, _stream ->
      send(test_pid, {:range, request})
      %GetChangedFilePathsResponse{changed_file_paths: changed}
    end)
  end

  defp revision(%{commit_sha: "", reference: reference}), do: {:reference, reference}
  defp revision(%{commit_sha: sha, reference: ""}), do: {:commit_sha, sha}

  defp start?(condition, switch \\ %{}) do
    params = %{
      "id" => UUID.uuid4(),
      "ppl_id" => UUID.uuid4(),
      "project_id" => "project",
      "prev_ppl_artefact_ids" => [],
      "branch_name" => "master",
      "label" => "master",
      "git_ref_type" => "branch",
      "pr_base" => "",
      "commit_sha" => "1234",
      "working_dir" => ".semaphore/",
      "commit_range" => "123...456",
      "yml_file_name" => "semaphore.yml"
    }

    target = %{"name" => "t", "pipeline_path" => "./t.yml", "auto_promote_when" => condition}

    assert {:ok, switch} = params |> Map.merge(switch) |> SwitchQueries.insert()
    assert {:ok, _target} = TargetQueries.insert(target, switch)

    case Actions.update_switch_and_start_trigger(switch.id, "passed", "") do
      {:ok, :nothing_to_start} -> {:ok, false}
      {:ok, pid} when is_pid(pid) -> {:ok, true}
      error -> error
    end
  end
end
