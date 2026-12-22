defmodule Ppl.Retention.WatermarkFlowTest do
  use ExUnit.Case

  import Ecto.Query
  import Mock

  alias Google.Protobuf.Timestamp
  alias InternalApi.Usage.OrganizationPolicyApply
  alias Ppl.EctoRepo
  alias Ppl.PplRequests.Model.PplRequests
  alias Ppl.Retention.Deleter
  alias Ppl.Retention.Policy
  alias Ppl.Retention.StateAgent
  alias Ppl.Retention.Watermarks

  @cutoff ~N[2025-06-01 12:00:00]

  setup do
    Test.Helpers.truncate_db()
    EctoRepo.delete_all(Watermarks)

    original_mode = Application.get_env(:ppl, :retention_mode)
    Application.put_env(:ppl, :retention_mode, "watermark")

    on_exit(fn ->
      Application.put_env(:ppl, :retention_mode, original_mode)
      EctoRepo.delete_all(Watermarks)
    end)

    if Process.whereis(StateAgent) == nil, do: start_supervised!(StateAgent)
    Policy.Worker.resume()
    :ok
  end

  test "a policy event deletes only unmarked pipelines older than the cutoff, after the grace period" do
    org_id = UUID.uuid4()

    old = for day <- 1..3, do: insert_pipeline(org_id, ~N[2025-05-01 10:00:00.000000], day)
    at_cutoff = insert_pipeline(org_id, ~N[2025-06-01 12:00:00.000000])
    newer = insert_pipeline(org_id, ~N[2025-06-02 10:00:00.000000])
    marked = insert_pipeline(org_id, ~N[2025-04-01 10:00:00.000000])
    other_org = insert_pipeline(UUID.uuid4(), ~N[2025-04-01 10:00:00.000000])
    set_expires_at(marked.id, NaiveDateTime.add(NaiveDateTime.utc_now(), 3600, :second))

    Policy.Worker.handle_message(event(org_id, @cutoff))

    assert [{^org_id, ~N[2025-06-01 12:00:00.000000]}] = watermarks()
    assert unmarked_count() == 6

    assert run_deleter() == 0
    assert EctoRepo.aggregate(PplRequests, :count) == 7

    make_effective()

    assert run_deleter() == 3
    assert Enum.all?(old, &(EctoRepo.get(PplRequests, &1.id) == nil))

    for kept <- [at_cutoff, newer, marked, other_org] do
      assert EctoRepo.get(PplRequests, kept.id)
    end
  end

  defp run_deleter do
    before = EctoRepo.aggregate(PplRequests, :count)

    with_mock Ppl.Retention.Events,
      publish_pipeline_deleted: fn _, _, _, _, _ -> :ok end,
      publish_workflow_deleted: fn _, _, _, _ -> :ok end do
      _cursors =
        Enum.reduce(1..4, %{}, fn _, cursors ->
          Deleter.Worker.delete_before_watermarks(:watermark, 2, cursors)
        end)
    end

    before - EctoRepo.aggregate(PplRequests, :count)
  end

  defp make_effective do
    past = NaiveDateTime.add(NaiveDateTime.utc_now(), -60, :second)
    EctoRepo.update_all(Watermarks, set: [effective_at: past])
  end

  defp watermarks do
    from(w in Watermarks, select: {w.organization_id, w.cutoff}) |> EctoRepo.all()
  end

  defp unmarked_count do
    from(pr in PplRequests, where: is_nil(pr.expires_at)) |> EctoRepo.aggregate(:count)
  end

  defp event(org_id, cutoff) do
    seconds = cutoff |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix()

    OrganizationPolicyApply.encode(%OrganizationPolicyApply{
      org_id: org_id,
      cutoff_date: %Timestamp{seconds: seconds, nanos: 0}
    })
  end

  defp insert_pipeline(org_id, inserted_at, offset_days \\ 0) do
    %PplRequests{
      id: UUID.uuid4(),
      ppl_artefact_id: UUID.uuid4(),
      wf_id: UUID.uuid4(),
      request_args: %{
        "organization_id" => org_id,
        "project_id" => UUID.uuid4(),
        "artifact_store_id" => UUID.uuid4(),
        "service" => "local"
      },
      request_token: UUID.uuid1(),
      definition: %{"version" => "v1.0", "blocks" => []},
      top_level: true,
      initial_request: true,
      prev_ppl_artefact_ids: [],
      inserted_at: NaiveDateTime.add(inserted_at, offset_days * 86_400, :second)
    }
    |> EctoRepo.insert!()
  end

  defp set_expires_at(id, expires_at) do
    from(pr in PplRequests, where: pr.id == ^id)
    |> EctoRepo.update_all(set: [expires_at: expires_at])
  end
end
