defmodule PreFlightChecks.Consumers.QueuesTest do
  @moduledoc """
  Pins the names and arguments of the queues. With other names the service would stop reading
  the queues that exist, and with other arguments the broker refuses to declare them.
  """
  use ExUnit.Case, async: false

  import PreFlightChecks.Wire, only: [int: 2, string: 2]

  alias PreFlightChecks.EctoRepo

  @seven_days 604_800_000

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(EctoRepo, shared: true)
    {:ok, connection} = AMQP.Connection.open(Application.get_env(:pre_flight_checks, :amqp_url))
    {:ok, channel} = AMQP.Channel.open(connection)
    purge(channel)

    on_exit(fn ->
      {:ok, channel} = AMQP.Channel.open(connection)
      purge(channel)
      AMQP.Connection.close(connection)
      Ecto.Adapters.SQL.Sandbox.stop_owner(pid)
    end)

    [channel: channel]
  end

  for exchange <- ["organization_exchange", "project_exchange"] do
    @exchange exchange
    @queue "pre_flight_checks_hub.#{exchange}.deleted"

    describe "the queue of #{exchange}" do
      test "exists with the same arguments and has one consumer", %{channel: channel} do
        assert {:ok, %{consumer_count: 1}} =
                 AMQP.Queue.declare(channel, @queue, durable: true, arguments: [])

        assert {:ok, %{consumer_count: 0}} =
                 AMQP.Queue.declare(channel, @queue <> ".delay.10",
                   durable: true,
                   arguments: [
                     {"x-dead-letter-exchange", :longstr, @queue},
                     {"x-dead-letter-routing-key", :longstr, "deleted"},
                     {"x-message-ttl", :long, 10_000}
                   ]
                 )

        assert {:ok, %{consumer_count: 0}} =
                 AMQP.Queue.declare(channel, @queue <> ".dead",
                   durable: true,
                   arguments: [{"x-message-ttl", :long, @seven_days}]
                 )

        for name <- [@exchange, @queue] do
          assert :ok = AMQP.Exchange.declare(channel, name, :direct, durable: true)
        end
      end

      test "keeps a message whose handler fails for a later try", %{channel: channel} do
        message = event_without_time()
        :ok = AMQP.Basic.publish(channel, @exchange, "deleted", message, persistent: true)

        assert {^message, meta} = wait_for(channel, @queue <> ".delay.10")
        assert meta.persistent
        assert [{"retry_count", :long, 1}] = meta.headers
        assert AMQP.Queue.message_count(channel, @queue <> ".dead") == 0
      end

      test "gives up on a message after ten tries", %{channel: channel} do
        message = event_without_time()
        options = [persistent: true, headers: [retry_count: 10]]
        :ok = AMQP.Basic.publish(channel, @exchange, "deleted", message, options)

        assert {^message, _meta} = wait_for(channel, @queue <> ".dead")
        assert AMQP.Queue.message_count(channel, @queue <> ".delay.10") == 0
      end

      test "drops a message that can't be read", %{channel: channel} do
        :ok = AMQP.Basic.publish(channel, @exchange, "deleted", "foo", [])
        Process.sleep(500)

        for queue <- [@queue, @queue <> ".delay.10", @queue <> ".dead"] do
          assert AMQP.Queue.message_count(channel, queue) == 0
        end
      end
    end
  end

  test "each exchange has its own handler", %{channel: channel} do
    time = string(2, int(1, 1_700_000_000))
    organization_deleted = string(1, "org") <> time
    project_deleted = string(1, "prj") <> time <> string(3, "org")

    :ok = AMQP.Basic.publish(channel, "organization_exchange", "deleted", organization_deleted)
    :ok = AMQP.Basic.publish(channel, "project_exchange", "deleted", project_deleted)
    Process.sleep(500)

    assert %{rows: traces} =
             EctoRepo.query!("""
             SELECT requester_id, organization_id, project_id, level, status
             FROM destroy_request_traces
             """)

    assert Enum.sort(traces) == [
             ["organization_deleted_event", "org", nil, 1, 2],
             ["project_deleted_event", "org", "prj", 2, 2]
           ]
  end

  # The time is optional on the wire, but the handlers need it.
  defp event_without_time, do: string(1, "without-time")

  defp wait_for(channel, queue, attempts \\ 50)
  defp wait_for(_channel, queue, 0), do: flunk("no message in #{queue}")

  defp wait_for(channel, queue, attempts) do
    case AMQP.Basic.get(channel, queue, no_ack: true) do
      {:ok, payload, meta} ->
        {payload, meta}

      {:empty, _meta} ->
        Process.sleep(100)
        wait_for(channel, queue, attempts - 1)
    end
  end

  defp purge(channel) do
    for exchange <- ["organization_exchange", "project_exchange"],
        suffix <- ["", ".delay.10", ".dead"] do
      {:ok, _} = AMQP.Queue.purge(channel, "pre_flight_checks_hub.#{exchange}.deleted#{suffix}")
    end
  end
end
