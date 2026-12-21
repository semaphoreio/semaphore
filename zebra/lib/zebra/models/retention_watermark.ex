defmodule Zebra.Models.RetentionWatermark do
  use Ecto.Schema

  import Ecto.Query

  alias Zebra.LegacyRepo

  @primary_key false
  schema "job_retention_watermarks" do
    field(:organization_id, Ecto.UUID, primary_key: true)
    field(:cutoff_date, :utc_datetime, primary_key: true)
    field(:effective_at, :utc_datetime)
  end

  # A cutoff is deletable only `grace_days` after it was first received. A cutoff
  # that moves back (longer retention) drops the later ones, like unmarking does.
  def record(org_id, cutoff_date, grace_days) do
    effective_at =
      DateTime.utc_now()
      |> DateTime.add(grace_days * 86_400, :second)
      |> DateTime.truncate(:second)

    LegacyRepo.transaction(fn ->
      from(w in __MODULE__,
        where: w.organization_id == ^org_id and w.cutoff_date > ^cutoff_date
      )
      |> LegacyRepo.delete_all()

      LegacyRepo.insert_all(
        __MODULE__,
        [%{organization_id: org_id, cutoff_date: cutoff_date, effective_at: effective_at}],
        on_conflict: :nothing
      )

      prune(org_id)
    end)

    :ok
  end

  def effective do
    now = DateTime.utc_now()

    from(w in __MODULE__,
      where: w.effective_at <= ^now,
      group_by: w.organization_id,
      select: {w.organization_id, max(w.cutoff_date)}
    )
    |> LegacyRepo.all()
  end

  def effective_cutoff(org_id) do
    Enum.find_value(effective(), fn {id, cutoff_date} -> id == org_id && cutoff_date end)
  end

  def clear(org_id) do
    from(w in __MODULE__, where: w.organization_id == ^org_id)
    |> LegacyRepo.delete_all()

    :ok
  end

  defp prune(org_id) do
    case effective_cutoff(org_id) do
      nil ->
        :ok

      cutoff_date ->
        from(w in __MODULE__,
          where: w.organization_id == ^org_id and w.cutoff_date < ^cutoff_date
        )
        |> LegacyRepo.delete_all()
    end
  end
end
