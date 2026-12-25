defmodule Scheduler.EventsConsumers.QueuesTest do
  @moduledoc """
  Old and new versions of the service read from the same queues during a deploy. The broker
  refuses to declare a queue or an exchange again with other settings, so they have to stay.
  """

  use ExUnit.Case

  alias Scheduler.EventsConsumers.{OrgBlocked, OrgUnblocked}

  @week_ms 604_800_000

  setup_all do
    close_connections()
    on_exit(&close_connections/0)

    start_supervised!(%{id: OrgBlocked, start: {OrgBlocked, :start_link, []}})
    start_supervised!(%{id: OrgUnblocked, start: {OrgUnblocked, :start_link, []}})
    :ok
  end

  setup do
    {:ok, connection} = AMQP.Connection.open(System.get_env("RABBITMQ_URL"))
    {:ok, channel} = AMQP.Channel.open(connection)
    on_exit(fn -> AMQP.Connection.close(connection) end)

    {:ok, connection: connection, channel: channel}
  end

  for event <- ["blocked", "unblocked"] do
    @tag queue: "periodic-scheduler.#{event}", key: event
    test "#{event}: the queues", %{channel: channel, queue: queue, key: key} do
      assert {:ok, %{consumer_count: 1}} = AMQP.Queue.declare(channel, queue, durable: true)

      assert {:ok, _} =
               AMQP.Queue.declare(channel, "#{queue}.delay.10",
                 durable: true,
                 arguments: [
                   {"x-dead-letter-exchange", :longstr, queue},
                   {"x-dead-letter-routing-key", :longstr, key},
                   {"x-message-ttl", :long, 10_000}
                 ]
               )

      assert {:ok, _} =
               AMQP.Queue.declare(channel, "#{queue}.dead",
                 durable: true,
                 arguments: [{"x-message-ttl", :long, @week_ms}]
               )
    end

    @tag queue: "periodic-scheduler.#{event}"
    test "#{event}: other settings are refused", %{connection: connection, queue: queue} do
      Process.flag(:trap_exit, true)

      for {name, options} <- [
            {queue, [durable: false]},
            {"#{queue}.delay.10", [durable: true]},
            {"#{queue}.dead", [durable: true]}
          ] do
        {:ok, channel} = AMQP.Channel.open(connection)

        assert {{:shutdown, {:server_initiated_close, 406, _}}, _} =
                 catch_exit(AMQP.Queue.declare(channel, name, options))
      end
    end

    @tag queue: "periodic-scheduler.#{event}"
    test "#{event}: the exchanges", %{channel: channel, queue: queue} do
      assert :ok = AMQP.Exchange.declare(channel, "organization_exchange", :direct, durable: true)
      assert :ok = AMQP.Exchange.declare(channel, queue, :direct, durable: true)
    end
  end

  test "a message that can't be read is confirmed, and the next one is handled", %{
    channel: channel
  } do
    for text <- ["not a message", <<10, 200>>, ""],
        event <- ["blocked", "unblocked"],
        do: AMQP.Basic.publish(channel, "organization_exchange", event, text)

    Process.sleep(1_000)

    for queue <- ["blocked", "unblocked"], suffix <- ["", ".dead"] do
      assert AMQP.Queue.message_count(channel, "periodic-scheduler.#{queue}#{suffix}") == 0
    end
  end

  # A consumer that is stopped leaves its connection open, and that one still gets messages
  defp close_connections do
    :ok = Application.stop(:amqp_client)
    :ok = Application.start(:amqp_client)
  end
end
