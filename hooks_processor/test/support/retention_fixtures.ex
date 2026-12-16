defmodule Support.RetentionFixtures do
  @moduledoc false

  alias HooksProcessor.EctoRepo, as: Repo
  alias HooksProcessor.Hooks.Model.Hooks

  def truncate do
    {:ok, _} = Ecto.Adapters.SQL.query(Repo, "truncate table workflows, builds;")
  end

  def insert_hook(org_id, opts) do
    id = UUID.uuid4()
    created_at = NaiveDateTime.add(NaiveDateTime.utc_now(), -86_400 * Keyword.get(opts, :days_ago, 0), :second)

    {1, _} =
      Repo.insert_all(Hooks, [
        %{
          id: id,
          organization_id: org_id,
          project_id: UUID.uuid4(),
          repository_id: UUID.uuid4(),
          provider: "git",
          state: "launching",
          request: %{},
          received_at: DateTime.utc_now(),
          expires_at: Keyword.get(opts, :expires_at),
          inserted_at: created_at,
          updated_at: created_at
        }
      ])

    id
  end

  def insert_build(hook_id) do
    {:ok, _} =
      Ecto.Adapters.SQL.query(Repo, "INSERT INTO builds (id, hook_id) VALUES ($1, $2)", [
        Ecto.UUID.dump!(UUID.uuid4()),
        Ecto.UUID.dump!(hook_id)
      ])
  end
end
