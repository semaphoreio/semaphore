defmodule Zebra.LegacyRepo.Migrations.AddHookIdIndexAtBuildsTable do
  use Ecto.Migration
  @disable_migration_lock true
  @disable_ddl_transaction true

  # Test/dev mirror of the github_hooks migration that owns this table in production.
  def change do
    create index(:builds, [:hook_id],
      name: "index_builds_on_hook_id",
      concurrently: true,
      if_not_exists: true
    )
  end
end
