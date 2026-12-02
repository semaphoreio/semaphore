defmodule RepositoryHub.Repo.Migrations.AddLastDescriptionToBuildStatusGuards do
  @moduledoc false
  use Ecto.Migration

  def change do
    alter table(:build_status_guards) do
      add(:last_description, :text, null: true)
    end
  end
end
