defmodule Ppl.Retention.Watermarks do
  @moduledoc """
  Per organization retention cutoffs used by the watermark retention mode.
  """

  use Ecto.Schema

  import Ecto.Query

  alias Ppl.EctoRepo

  @primary_key false
  schema "retention_watermarks" do
    field :organization_id, :string, primary_key: true
    field :cutoff, :naive_datetime_usec, primary_key: true
    field :effective_at, :naive_datetime_usec
  end

  # A cutoff is deletable only `grace_period_days` after it was first received. A
  # cutoff that moves back (longer retention) drops the later ones, like unmarking does.
  def record(org_id, cutoff, grace_period_days) do
    effective_at = NaiveDateTime.add(NaiveDateTime.utc_now(), grace_period_days * 86_400, :second)
    {microsecond, _precision} = cutoff.microsecond
    cutoff = %{cutoff | microsecond: {microsecond, 6}}

    EctoRepo.transaction(fn ->
      from(w in __MODULE__, where: w.organization_id == ^org_id and w.cutoff > ^cutoff)
      |> EctoRepo.delete_all()

      EctoRepo.insert_all(
        __MODULE__,
        [%{organization_id: org_id, cutoff: cutoff, effective_at: effective_at}],
        on_conflict: :nothing
      )

      prune(org_id)
    end)

    :ok
  end

  def effective do
    now = NaiveDateTime.utc_now()

    from(w in __MODULE__,
      where: w.effective_at <= ^now,
      group_by: w.organization_id,
      select: {w.organization_id, max(w.cutoff)}
    )
    |> EctoRepo.all()
  end

  def effective_cutoff(org_id) do
    Enum.find_value(effective(), fn {id, cutoff} -> id == org_id && cutoff end)
  end

  def clear(org_id) do
    from(w in __MODULE__, where: w.organization_id == ^org_id) |> EctoRepo.delete_all()
    :ok
  end

  defp prune(org_id) do
    case effective_cutoff(org_id) do
      nil ->
        :ok

      cutoff ->
        from(w in __MODULE__, where: w.organization_id == ^org_id and w.cutoff < ^cutoff)
        |> EctoRepo.delete_all()
    end
  end
end
