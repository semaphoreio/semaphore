defmodule Zebra.LegacyRepo.Migrations.CreateJobRetentionDeletionCursors do
  use Ecto.Migration

  def change do
    create_if_not_exists table(:job_retention_deletion_cursors, primary_key: false) do
      add(:organization_id, :uuid, null: false, primary_key: true)
      add(:created_at, :utc_datetime, null: false)
      add(:job_id, :uuid, null: false)
      add(:set_at, :utc_datetime, null: false)
    end
  end
end
