defmodule Zebra.Models.RetentionDeletionCursor do
  use Ecto.Schema

  import Ecto.Query

  alias Zebra.LegacyRepo

  @primary_key false
  schema "job_retention_deletion_cursors" do
    field(:organization_id, Ecto.UUID, primary_key: true)
    field(:created_at, :utc_datetime)
    field(:job_id, Ecto.UUID)
    field(:set_at, :utc_datetime)
  end

  def get(org_id) do
    from(c in __MODULE__,
      where: c.organization_id == ^org_id,
      select: {{c.created_at, c.job_id}, c.set_at}
    )
    |> LegacyRepo.one()
  end

  # Forward only: the deleter pods share the cursor and commit out of order.
  def advance(org_id, {created_at, job_id}) do
    LegacyRepo.query!(
      """
      INSERT INTO job_retention_deletion_cursors AS c (organization_id, created_at, job_id, set_at)
      VALUES ($1, $2, $3, now())
      ON CONFLICT (organization_id) DO UPDATE
      SET created_at = EXCLUDED.created_at, job_id = EXCLUDED.job_id
      WHERE (c.created_at, c.job_id) < (EXCLUDED.created_at, EXCLUDED.job_id)
      """,
      [Ecto.UUID.dump!(org_id), created_at, Ecto.UUID.dump!(job_id)]
    )

    :ok
  end

  def touch(org_id) do
    from(c in __MODULE__, where: c.organization_id == ^org_id)
    |> LegacyRepo.update_all(set: [set_at: DateTime.truncate(DateTime.utc_now(), :second)])

    :ok
  end
end
