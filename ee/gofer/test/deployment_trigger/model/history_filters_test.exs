defmodule Gofer.DeploymentTrigger.Model.HistoryFiltersTest do
  @moduledoc """
  How a filter on a promotion parameter is read: as a regular expression, with wildcards or as
  text. Which one it is depends on whether the expression compiles, so this pins the choice too.
  """
  use ExUnit.Case

  alias Gofer.Deployment.Model.Deployment
  alias Gofer.DeploymentTrigger.Model.{DeploymentTrigger, HistoryPage}
  alias Gofer.EctoRepo
  alias Gofer.Switch.Model.Switch

  @values [
    "main",
    "v1.2.3",
    "v1x2x3",
    "a*b",
    "a%b",
    "a_b",
    "axb",
    "a+b",
    "aab",
    "[x",
    "x]",
    "(y",
    "a\\b",
    "été",
    "ete",
    "Main",
    "a b",
    "12",
    "aaaa",
    ""
  ]

  @filters [
    {"ma.n", :expression, ["main"]},
    {"v1.2.3", :expression, ["v1.2.3", "v1x2x3"]},
    {"v1\\.2\\.3", :expression, ["v1.2.3"]},
    {"^main$", :text, []},
    {"ma.n$", :expression, ["main"]},
    {".*", :expression, :all},
    {"*", :wildcard, :all},
    {"a*b", :wildcard, ["a b", "a%b", "a*b", "a+b", "a\\b", "a_b", "aab", "axb"]},
    {"a%b", :wildcard, ["a b", "a%b", "a*b", "a+b", "a\\b", "a_b", "aab", "axb"]},
    {"a_b", :text, ["a_b"]},
    {"a+b", :expression, ["aab"]},
    {"a\\+b", :expression, ["a+b"]},
    {"[x", :text, ["[x"]},
    {"x]", :expression, ["x]"]},
    {"(y", :text, ["(y"]},
    {"[a-z]+", :expression, ["aaaa", "aab", "axb", "ete", "main"]},
    {"[[:alpha:]]+", :expression, ["Main", "aaaa", "aab", "axb", "ete", "main", "été"]},
    {"[[:upper:]].*", :expression, ["Main"]},
    {"[^a-z]+", :expression, ["12"]},
    {"\\d+", :expression, ["12"]},
    {"\\w+", :expression,
     ["12", "Main", "a_b", "aaaa", "aab", "axb", "ete", "main", "v1x2x3", "été"]},
    {"\\W+", :expression, []},
    {"\\w{3}", :expression, ["a_b", "aab", "axb", "ete", "été"]},
    {"[\\w]+", :expression,
     ["12", "Main", "a_b", "aaaa", "aab", "axb", "ete", "main", "v1x2x3", "été"]},
    {"é.é", :expression, ["été"]},
    {"\\w\\w\\w\\w", :expression, ["Main", "aaaa", "main"]},
    {"[é]t[é]", :expression, ["été"]},
    {".t.", :expression, ["ete", "été"]},
    {"main|12", :expression, ["12", "main"]},
    {"(main|12)", :expression, ["12", "main"]},
    {"(main|12)+", :text, []},
    {"a{2,3}b", :expression, ["aab"]},
    {"a{4}", :expression, ["aaaa"]},
    {"a{10,}", :text, []},
    {"a{,3}", :expression, []},
    {"a{,4}b", :expression, []},
    {"\\p{L}+", :expression, :invalid_regular_expression},
    {"\\x61.*", :expression, ["a b", "a%b", "a*b", "a+b", "a\\b", "a_b", "aaaa", "aab", "axb"]},
    {"\\bmain\\b", :expression, []},
    {"\\Amain\\z", :expression, :invalid_regular_expression},
    {"\\Rx", :expression, :invalid_regular_expression},
    {"\\h+", :expression, :invalid_regular_expression},
    {"a\\sb", :expression, ["a b"]},
    {".+\\", :text, []},
    {"\\Q.\\E", :expression, :invalid_regular_expression},
    {"a\\Kb", :expression, :invalid_regular_expression},
    {"[a-\\d]+", :text, []},
    {"[[:foo:]]", :text, []},
    {"[z-a]", :text, []},
    {"(?i)MAIN.", :text, []},
    {"(?:ma)in.", :text, []},
    {"(a)\\1.", :expression, ["aab"]},
    {"\\1.", :text, []},
    {"\\g{1}.", :text, []},
    {"a++b", :expression, :invalid_regular_expression},
    {"a?+b", :expression, :invalid_regular_expression},
    {"a*+b", :expression, :invalid_regular_expression},
    {"[", :text, []},
    {"\\", :text, []},
    {".", :expression, []},
    {"+", :text, []}
  ]

  setup_all do
    EctoRepo.query!("TRUNCATE TABLE deployment_triggers CASCADE")
    target = insert_target()
    switch = insert_switch()
    for value <- @values, do: insert_trigger(target, switch, value)
    on_exit(fn -> EctoRepo.query!("TRUNCATE TABLE deployment_triggers CASCADE") end)
    {:ok, target: target}
  end

  for {filter, kind, values} <- @filters do
    @tag filter: filter, kind: kind, values: values
    test "#{inspect(filter)} is read as #{kind}", ctx do
      values = if ctx.values == :all, do: Enum.sort(@values), else: ctx.values
      assert load(ctx.target, ctx.filter) == {ctx.kind, values}
    end
  end

  test "an expression that takes too long isn't used as one, and the caller goes on", ctx do
    {:links, links} = Process.info(self(), :links)
    assert {:text, []} = load(ctx.target, "a+a+a+a+a+[bc]")
    assert Enum.any?(1..600, fn _ -> back_to?(links) end)
  end

  test "a filter over the longest length matches nothing", ctx do
    assert {:nothing, []} = load(ctx.target, String.duplicate("a", 101))
  end

  defp load(target, filter) do
    test = self()

    :telemetry.attach(
      "history-filters",
      [:gofer, :ecto_repo, :query],
      &__MODULE__.send_query/4,
      test
    )

    page = %HistoryPage{
      deployment_id: target.id,
      current_cursor: :FIRST,
      filters: %{parameter1: filter},
      max_size: 100
    }

    %{results: results} = HistoryPage.load(page)
    {kind(), results |> Enum.map(& &1.parameter1) |> Enum.sort()}
  rescue
    error in Postgrex.Error -> {kind(), error.postgres.code}
  after
    :telemetry.detach("history-filters")
  end

  def send_query(_event, _measurements, %{query: query}, test), do: send(test, {:query, query})

  defp back_to?(links) do
    Process.sleep(50)
    Process.info(self(), :links) == {:links, links}
  end

  defp kind do
    assert_received {:query, query}

    cond do
      query =~ ~s("parameter1" ~ $) -> :expression
      query =~ ~s("parameter1" LIKE $) -> :wildcard
      query =~ ~s("parameter1" = $) -> :text
      true -> :nothing
    end
  end

  defp insert_target do
    %Deployment{}
    |> Deployment.changeset(%{
      name: "production",
      organization_id: UUID.uuid4(),
      project_id: UUID.uuid4(),
      unique_token: UUID.uuid4(),
      created_by: UUID.uuid4(),
      updated_by: UUID.uuid4(),
      subject_rules: [%{type: :ANY, subject_id: ""}],
      object_rules: [%{type: :BRANCH, match_mode: :ALL, pattern: ""}]
    })
    |> Ecto.Changeset.put_change(:state, :FINISHED)
    |> Ecto.Changeset.put_change(:result, :SUCCESS)
    |> EctoRepo.insert!()
  end

  defp insert_switch do
    %Switch{}
    |> Switch.changeset(%{
      id: UUID.uuid4(),
      ppl_id: UUID.uuid4(),
      prev_ppl_artefact_ids: [],
      branch_name: "main",
      git_ref_type: "branch",
      label: "main"
    })
    |> EctoRepo.insert!()
  end

  defp insert_trigger(target, switch, value) do
    EctoRepo.insert!(%DeploymentTrigger{
      deployment_id: target.id,
      switch_id: switch.id,
      git_ref_type: "branch",
      git_ref_label: "main",
      triggered_by: "user",
      triggered_at: DateTime.utc_now(),
      switch_trigger_id: UUID.uuid4(),
      target_name: "production",
      request_token: UUID.uuid4(),
      switch_trigger_params: %{},
      parameter1: value
    })
  end
end
