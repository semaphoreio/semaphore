defmodule Support.RetentionFixtures do
  @moduledoc false

  import Ecto.Query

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
          inserted_at: created_at,
          updated_at: created_at
        }
      ])

    if expires_at = Keyword.get(opts, :expires_at) do
      Repo.update_all(hook(id), set: [expires_at: expires_at])
    end

    id
  end

  def exists?(id), do: Repo.exists?(hook(id))

  def expires_at(id), do: Repo.one(from(h in hook(id), select: type(h.expires_at, :naive_datetime_usec)))

  defp hook(id), do: from(h in "workflows", where: h.id == type(^id, Ecto.UUID))

  def insert_build(hook_id) do
    {:ok, _} =
      Ecto.Adapters.SQL.query(Repo, "INSERT INTO builds (id, hook_id) VALUES ($1, $2)", [
        Ecto.UUID.dump!(UUID.uuid4()),
        Ecto.UUID.dump!(hook_id)
      ])
  end
end
