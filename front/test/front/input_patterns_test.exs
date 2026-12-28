defmodule Front.InputPatternsTest do
  @moduledoc """
  Pins which patterns are accepted in a deployment target, and which values fit the pattern of a
  task parameter. Other services read the same patterns, so an answer here has to be theirs.
  """

  use FrontWeb.ConnCase

  alias Front.Models.DeploymentTarget.ObjectItem
  alias Support.Stubs.DB

  @accepted [
    "master",
    "release\\/.*",
    "^v\\d+\\.\\d+$",
    "^(?!wip).+$",
    "^(\\w+)-\\1$",
    "(?<=release-)\\d+",
    "^[\\w-]+$",
    "^[a-zA-Z0-9-_]+$",
    "^\\p{L}+$",
    "^été$",
    "^[[:alnum:]]+$",
    # a hyphen after a class can't be a range
    "^[\\w-.]+$",
    "^[\\w-/]+$",
    "^[\\d-_]+$",
    "^[\\s-z]+$",
    "^[[:alnum:]-_]+$",
    "^[\\w-.]+\\/[\\d-_]+$",
    # a letter that has no meaning with a backslash
    "^\\main$",
    "^\\main\\@host$",
    "^[\\i]$",
    "[\\B]",
    # braces that aren't a repetition
    "^a{,3}$",
    "^a{1, 3}$",
    "^a{ 2 }$",
    "^\\Q[\\w-.]\\E$"
  ]

  @refused [
    "release/[",
    "(",
    ")",
    "*",
    "a**",
    "[z-a]",
    "\\",
    "(?<n",
    "\\user",
    "\\1",
    "[a-\\d",
    "[a-\\B]",
    "a{3,1}",
    "(?z)",
    "[[:foo:]]",
    "[\\w-.",
    "\\p{Foo}"
  ]

  # {pattern, value, does the value fit}
  @values [
    {"^[0-9]+$", "42", true},
    {"^[0-9]+$", "4x", false},
    {"^v\\d{1,3}$", "v1000", false},
    {"^v1$", "v1\n", true},
    {"^[\\w-.]+$", "a-1.x", true},
    {"^[\\w-.]+$", "a/1.x", false},
    {"^[^\\s-_]+$", "a-b", false},
    {"^\\main$", "main", true},
    {"^a{,3}$", "aa", false},
    {"^a{,3}$", "a{,3}", true},
    {"^a{1, 3}$", "aa", false},
    {"^a{1,3}$", "aa", true},
    {"^\\Qa{,3}\\E$", "a{,3}", true},
    {"^.$", "é", false},
    {"^..$", "é", true},
    {"^\\w+$", "tete", true},
    {"(?i)^MAIN$", "main", true},
    # a pattern that isn't valid fits no value
    {"[", "[", false},
    {"(a+)+$", String.duplicate("a", 40) <> "b", false}
  ]

  test "patterns that are accepted in a deployment target" do
    assert Enum.reject(@accepted, &valid?/1) == []
  end

  test "patterns that are refused in a deployment target" do
    assert Enum.filter(@refused, &valid?/1) == []
  end

  # Every character is compared byte by byte, so the 256 bytes show what each name gives.
  test "the characters that a project name can have" do
    allowed = for byte <- 0..255, valid_name?("a" <> <<byte>> <> "b"), do: byte

    assert allowed ==
             Enum.concat([
               ~c"-.",
               ?0..?9,
               ?A..?Z,
               ~c"_",
               ?a..?z,
               [0xAA, 0xB5, 0xBA],
               0xC0..0xD6,
               0xD8..0xF6,
               0xF8..0xFF
             ])

    assert Enum.map(["tête", "été", "проект", "", "a b", "a\n"], &valid_name?/1) ==
             [true, false, false, false, false, false]
  end

  describe "values of task parameters" do
    @describetag capture_log: true

    setup %{conn: conn} do
      Support.Stubs.build_shared_factories()
      user = DB.first(:users)
      org = DB.first(:organizations)
      Support.Stubs.PermissionPatrol.allow_everything(org.id, user.id)

      conn =
        conn
        |> put_req_header("x-semaphore-org-id", org.id)
        |> put_req_header("x-semaphore-user-id", user.id)

      {:ok, conn: conn}
    end

    test "start a workflow only if they fit the pattern", %{conn: conn} do
      for {pattern, value, fits?} <- @values do
        assert {pattern, value, started?(conn, pattern, value)} == {pattern, value, fits?}
      end
    end
  end

  defp valid?(pattern),
    do: ObjectItem.changeset(%ObjectItem{}, %{match_mode: 2, pattern: pattern}).valid?

  defp valid_name?(name) do
    changeset = Front.Models.Project.changeset(%Front.Models.Project{run: false}, %{name: name})
    not Keyword.has_key?(changeset.errors, :name)
  end

  defp started?(conn, pattern, value) do
    parameter = %{
      name: "P",
      required: true,
      regex_pattern: pattern,
      validate_input_format: true
    }

    scheduler =
      Support.Stubs.Scheduler.create(DB.first(:projects), DB.first(:users),
        name: "s",
        recurring: false,
        at: "",
        reference: "refs/heads/master",
        pipeline_file: "pipeline.yml",
        parameters: [parameter]
      )

    path = schedulers_path(conn, :trigger_just_run, scheduler.project_id, scheduler.id)
    post(conn, path, %{"parameters" => %{"0" => %{"name" => "P", "value" => value}}})

    DB.find_all_by(:triggers, :periodic_id, scheduler.id) != []
  end
end
