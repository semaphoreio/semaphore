defmodule Notifications.Workers.ConsumersTest do
  @moduledoc "Both consumers, with events that come from the broker."

  use Notifications.DataCase

  alias InternalApi.{Organization, Plumber}
  alias Notifications.Models.Notification

  setup do
    {:ok, connection} = AMQP.Connection.open(Application.fetch_env!(:notifications, :amqp_url))
    {:ok, channel} = AMQP.Channel.open(connection)
    on_exit(fn -> AMQP.Connection.close(connection) end)

    {:ok, channel: channel}
  end

  test "the notifications of a deleted organization are deleted", %{channel: channel} do
    [org_id, other_org_id] = [Ecto.UUID.generate(), Ecto.UUID.generate()]

    for org_id <- [org_id, other_org_id],
        do: Repo.insert!(%Notification{org_id: org_id, name: "n", spec: %{}})

    event =
      Organization.OrganizationDeleted.encode(%Organization.OrganizationDeleted{org_id: org_id})

    :ok = AMQP.Basic.publish(channel, "organization_exchange", "deleted", event)

    wait_until(fn -> Repo.aggregate(Notification, :count) == 1 end)
    assert [%{org_id: ^other_org_id}] = Repo.all(Notification)
    assert messages(channel, "notifications.destroyer.deleted.delay.10") == 0
  end

  test "an event that can't be handled waits for the next try", %{channel: channel} do
    delay_queue = "notifications.pipeline_finished.done.delay.10"

    GrpcMock.stub(PipelinesMock, :describe, fn _, _ ->
      raise GRPC.RPCError, status: :unavailable, message: "down"
    end)

    event = Plumber.PipelineEvent.encode(%Plumber.PipelineEvent{pipeline_id: "p"})
    :ok = AMQP.Basic.publish(channel, "pipeline_state_exchange", "done", event)

    wait_until(fn -> messages(channel, delay_queue) == 1 end)
    assert {:ok, ^event, %{headers: headers}} = AMQP.Basic.get(channel, delay_queue, no_ack: true)
    assert {"retry_count", :long, 1} in headers
    assert messages(channel, "notifications.pipeline_finished.done.dead") == 0
  end

  defp messages(channel, queue) do
    {:ok, %{message_count: count}} = AMQP.Queue.declare(channel, queue, passive: true)
    count
  end

  defp wait_until(condition, tries \\ 100) do
    cond do
      condition.() ->
        :ok

      tries == 0 ->
        flunk("Nothing happened in 5 seconds")

      true ->
        Process.sleep(50)
        wait_until(condition, tries - 1)
    end
  end
end
