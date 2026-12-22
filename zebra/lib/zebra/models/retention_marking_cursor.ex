defmodule Zebra.Models.RetentionMarkingCursor do
  use Ecto.Schema

  import Ecto.Query

  alias Zebra.LegacyRepo

  @primary_key false
  schema "job_retention_marking_cursors" do
    field(:organization_id, Ecto.UUID, primary_key: true)
    field(:created_at, :utc_datetime)
    field(:job_id, Ecto.UUID)
  end

  def lock(org_id) do
    LegacyRepo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [
      "job_retention_marking:" <> org_id
    ])

    :ok
  end

  def get(org_id) do
    from(c in __MODULE__,
      where: c.organization_id == ^org_id,
      select: {c.created_at, c.job_id}
    )
    |> LegacyRepo.one()
  end

  def put(org_id, {created_at, job_id}) do
    LegacyRepo.insert_all(
      __MODULE__,
      [%{organization_id: org_id, created_at: created_at, job_id: job_id}],
      on_conflict: {:replace, [:created_at, :job_id]},
      conflict_target: [:organization_id]
    )

    :ok
  end

  def delete(org_id) do
    from(c in __MODULE__, where: c.organization_id == ^org_id)
    |> LegacyRepo.delete_all()

    :ok
  end
end
