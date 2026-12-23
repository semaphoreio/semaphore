defmodule HooksProcessor.QueuesTest do
  @moduledoc """
  Old and new versions of the service read from the same queues during a deploy. The broker
  refuses to declare a queue or an exchange again with other settings, so they have to stay.
  """

  use ExUnit.Case

  @retry_delay_ms 10_000
  @week_ms 604_800_000

  setup do
    {:ok, connection} = :hooks_processor |> Application.get_env(:amqp_url) |> AMQP.Connection.open()
    {:ok, channel} = AMQP.Channel.open(connection)
    on_exit(fn -> AMQP.Connection.close(connection) end)

    {:ok, connection: connection, channel: channel}
  end

  test "the queue for the messages, with one consumer", %{channel: channel} do
    assert {:ok, %{consumer_count: 1}} = AMQP.Queue.declare(channel, "hooks_processor.test", durable: true)
  end

  test "the queue for the messages that wait for another try", %{channel: channel} do
    assert {:ok, _} =
             AMQP.Queue.declare(channel, "hooks_processor.test.delay.10",
               durable: true,
               arguments: [
                 {"x-dead-letter-exchange", :longstr, "hooks_processor.test"},
                 {"x-dead-letter-routing-key", :longstr, "test"},
                 {"x-message-ttl", :long, @retry_delay_ms}
               ]
             )
  end

  test "the queue for the messages that were given up", %{channel: channel} do
    assert {:ok, _} =
             AMQP.Queue.declare(channel, "hooks_processor.test.dead",
               durable: true,
               arguments: [{"x-message-ttl", :long, @week_ms}]
             )
  end

  test "other settings are refused", %{connection: connection} do
    Process.flag(:trap_exit, true)

    for {name, options} <- [
          {"hooks_processor.test", [durable: false]},
          {"hooks_processor.test.delay.10", [durable: true]},
          {"hooks_processor.test.dead", [durable: true]}
        ] do
      {:ok, channel} = AMQP.Channel.open(connection)

      assert {{:shutdown, {:server_initiated_close, 406, _}}, _} =
               catch_exit(AMQP.Queue.declare(channel, name, options))
    end
  end

  test "the exchanges", %{channel: channel} do
    assert :ok = AMQP.Exchange.declare(channel, "received_webhooks_exchange", :direct, durable: true)
    assert :ok = AMQP.Exchange.declare(channel, "hooks_processor.test", :direct, durable: true)
  end
end
