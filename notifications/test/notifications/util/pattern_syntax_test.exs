defmodule Notifications.Util.PatternSyntaxTest do
  @moduledoc "Which patterns a rule can have, and what they match."

  use Notifications.DataCase

  alias Notifications.Models.{Notification, Pattern, Rule}
  alias Notifications.Util.Validator
  alias Notifications.Workers.Coordinator.Filter
  alias Semaphore.Notifications.V1alpha.Notification.Spec

  @org_id Ecto.UUID.generate()

  @accepted String.split(~S"""
            // /^master$/ /^release-.*$/ /^s2-*/ /[\w.-]+/ /[\w-.]+/ /^[\w-\/]+$/ /[\d-_]/ /^\w+$/
            /\i/ /\y/ /^a{,3}$/ /{/ /a{2}/ /a{2,}/ /a++/ /(?i)main/ /^(?!main$).*/ /(?<=v)1/
            /(?<n>a)/ /(?P<n>a)/ /\Aa\z/ /\bfoo\b/ /[[:alpha:]]+/ /\p{L}/ /(a)\1/ /\Qa.b\E/ /a#b/
            /ž/ /\// /]/ /[]]/ /^(a+)+$/ master /a/i /[z-a]/i /
            """)

  @refused String.split(~S"""
           /(/ /)/ /[/ /*/ /+/ /?/ /a**/ /a{2,1}/ /[z-a]/ /[[:foo:]]/ /(?<n/ /\u0041/ /\c/ /a|*/
           """)

  test "the same patterns are accepted and refused" do
    assert Enum.reject(@accepted, &(validate([&1]) == {:ok, :valid})) == []

    for pattern <- @refused do
      assert validate([pattern]) ==
               {:error, :invalid_argument, "Pattern #{pattern} is not a valid regex statement"}
    end

    assert validate(["/(/", "/a/", "/[/"]) ==
             {:error, :invalid_argument, "Patterns [/(/, /[/] are not valid regex statements"}
  end

  test "what they match" do
    for {pattern, matches, others} <- [
          {"master", ["master"], ["Master", "master2"]},
          {"/^master$/", ["master"], ["Master", "xmaster"]},
          {"/^release-.*$/", ["release-", "release-1"], ["xrelease-1"]},
          {"/(?i)main/", ["MAIN", "domain"], ["dev"]},
          {"/^(?!main$).*/", ["dev", "mainly"], ["main"]},
          {"/^\\w+$/", ["abc", "žš"], ["a-b"]},
          {"//", ["", "x"], []},
          {"/", ["/"], ["x"]},
          {"/a/i", ["/a/i"], ["a", "A"]},
          {" /a/ ", [" /a/ "], ["a"]},
          {"  ", ["  "], ["", " "]}
        ] do
      insert_rule(pattern)

      for project <- matches,
          do: assert({pattern, project, 1} == {pattern, project, matching_rules(project)})

      for project <- others,
          do: assert({pattern, project, 0} == {pattern, project, matching_rules(project)})

      Repo.delete_all(Notification)
    end
  end

  test "a pattern is stored without its slashes" do
    for {pattern, regex, term} <- [
          {"/a/", true, "a"},
          {"//", true, ""},
          {"/", false, "/"},
          {"/a/i", false, "/a/i"},
          {"/a/\n", true, "a/"},
          {"/[\\w-.]/", true, "[\\w-.]"}
        ] do
      assert %{regex: ^regex, term: ^term} = Pattern.new(@org_id, nil, pattern, "project")
    end
  end

  defp validate(patterns) do
    filter = %Spec.Rule.Filter{
      projects: patterns,
      branches: [],
      pipelines: [],
      blocks: [],
      results: [],
      tags: []
    }

    Validator.validate_regex_patterns(%Semaphore.Notifications.V1alpha.Notification{
      spec: %Spec{rules: [%Spec.Rule{filter: filter}]}
    })
  end

  defp insert_rule(pattern) do
    notification = Repo.insert!(%Notification{org_id: @org_id, name: "n", spec: %{}})
    rule = Repo.insert!(%Rule{org_id: @org_id, notification_id: notification.id, name: "r"})

    for {type, term} <- [{"project", pattern}, {"branch", "//"}, {"pipeline", "//"}],
        do: Repo.insert!(Pattern.new(@org_id, rule.id, term, type))

    Repo.insert!(Pattern.new(@org_id, rule.id, "//", "result"))
  end

  defp matching_rules(project),
    do: length(Filter.find_rules(@org_id, project, "main", "", "semaphore.yml", "passed"))
end
