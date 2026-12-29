defmodule RepositoryHub.Repo.Migrations.AddLastDigestToBuildStatusGuards do
  @moduledoc false
  use Ecto.Migration

  def change do
    alter table(:build_status_guards) do
      add(:last_digest, :string, null: true)
    end
  end
end
