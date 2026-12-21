defmodule Zebra.LegacyRepo.Migrations.CreateJobRetentionWatermarks do
  use Ecto.Migration

  def change do
    create_if_not_exists table(:job_retention_watermarks, primary_key: false) do
      add(:organization_id, :uuid, null: false, primary_key: true)
      add(:cutoff_date, :utc_datetime, null: false, primary_key: true)
      add(:effective_at, :utc_datetime, null: false)
    end
  end
end
