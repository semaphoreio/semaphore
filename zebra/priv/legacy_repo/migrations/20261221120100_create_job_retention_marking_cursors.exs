defmodule Zebra.LegacyRepo.Migrations.CreateJobRetentionMarkingCursors do
  use Ecto.Migration

  def change do
    create_if_not_exists table(:job_retention_marking_cursors, primary_key: false) do
      add(:organization_id, :uuid, null: false, primary_key: true)
      add(:created_at, :utc_datetime, null: false)
      add(:job_id, :uuid, null: false)
    end
  end
end
