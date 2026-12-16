defmodule HooksProcessor.EctoRepo.Migrations.AddRetentionToWorkflows do
  use Ecto.Migration

  # Test/dev mirror of the github_hooks migrations that own these tables in production.
  def change do
    alter table(:workflows) do
      add :expires_at, :naive_datetime_usec
    end

    create index(:workflows, [:expires_at],
             name: "index_workflows_on_expires_not_null",
             where: "expires_at IS NOT NULL"
           )

    create index(:workflows, [:organization_id, :created_at],
             name: "index_workflows_on_organization_created_expires_is_null",
             where: "expires_at IS NULL"
           )

    create table(:builds, primary_key: false) do
      add :id, :uuid, primary_key: true
      add :hook_id, :uuid
    end

    create index(:builds, [:hook_id], name: "index_builds_on_hook_id")
  end
end
