defmodule Ppl.EctoRepo.Migrations.AddProjectIdInsertedAtIndexToPipelines do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  # Lists a project's pipelines newest first by reading only that project's rows,
  # instead of the planner choosing between the project_id and inserted_at indexes.
  def change do
    create_if_not_exists(
      index(
        :pipelines,
        [:project_id, :inserted_at],
        name: :pipelines_project_id_inserted_at_index,
        concurrently: true
      )
    )
  end
end
