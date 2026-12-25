defmodule Audit.Repo.Migrations.CreateRetentionDeletions do
  use Ecto.Migration

  def change do
    create table(:retention_deletions) do
      add :run_id, :binary_id, null: false
      add :org_id, :binary_id, null: false
      add :deleted, :integer, null: false
      add :oldest_event_at, :utc_datetime, null: false
      add :newest_event_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:retention_deletions, [:run_id, :org_id])
    create index(:retention_deletions, [:org_id])
  end
end
