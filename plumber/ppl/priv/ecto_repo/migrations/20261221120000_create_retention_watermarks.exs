defmodule Ppl.EctoRepo.Migrations.CreateRetentionWatermarks do
  use Ecto.Migration

  def change do
    create_if_not_exists table(:retention_watermarks, primary_key: false) do
      add :organization_id, :string, null: false, primary_key: true
      add :cutoff, :naive_datetime_usec, null: false, primary_key: true
      add :effective_at, :naive_datetime_usec, null: false
    end
  end
end
