defmodule Audit.Retention.Deletion do
  @moduledoc """
  The record of what the retention deleter removed: one row per organization per
  run, with the number of its audit events deleted and the oldest and newest of
  their timestamps. It is written in the same transaction as the delete.
  """

  use Ecto.Schema

  schema "retention_deletions" do
    field(:run_id, :binary_id)
    field(:org_id, :binary_id)
    field(:deleted, :integer)
    field(:oldest_event_at, :utc_datetime)
    field(:newest_event_at, :utc_datetime)

    timestamps(type: :utc_datetime)
  end
end
