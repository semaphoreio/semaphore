defmodule Dashboardhub.Events.Test do
  @moduledoc """
  The messages that other services read from RabbitMQ, with a real broker.
  """

  use ExUnit.Case

  import Dashboardhub.Messages
  import Dashboardhub.Wire

  alias Dashboardhub.Events
  alias Dashboardhub.Repo
  alias Dashboardhub.Store

  @exchange "dashboard_exchange"

  setup do
    Store.clear!()

    {:ok, connection} =
      :dashboardhub |> Application.fetch_env!(:amqp_url) |> AMQP.Connection.open()

    {:ok, channel} = AMQP.Channel.open(connection)

    # Declaring it again with other arguments would be refused by the broker.
    :ok = AMQP.Exchange.declare(channel, @exchange, :direct, durable: true)
    {:ok, %{queue: queue}} = AMQP.Queue.declare(channel, "", exclusive: true)

    for key <- ["created", "updated", "deleted"],
        do: :ok = AMQP.Queue.bind(channel, queue, @exchange, routing_key: key)

    on_exit(fn -> AMQP.Connection.close(connection) end)
    {:ok, channel: channel, queue: queue}
  end

  for api <- [:public, :internal] do
    @api api

    test "#{api} API publishes one event for each change", context do
      request(@api, :create, [dashboard("a", "", [])])
      [%{id: id}] = Repo.all(Repo.Dashboard)
      assert_event(context, "created", id)

      request(@api, :update, ["a", dashboard("b", "", [])])
      assert_event(context, "updated", id)

      request(@api, :delete, ["b"])
      assert_event(context, "deleted", id)

      assert next(context, 0) == nil
    end

    test "#{api} API publishes nothing for a request that is refused or only reads", context do
      for {method, args} <- [
            create: [dashboard("A", "", [])],
            create: [dashboard("a", "", [{"", "x", []}])],
            update: ["a", dashboard("b", "", [])],
            delete: ["a"],
            get: ["a"],
            list: [0, ""]
          ],
          do: request(@api, method, args)

      Process.sleep(200)
      assert next(context, 0) == nil
    end

    test "#{api} API answers with an error if the broker is down, and the change stays" do
      url = Application.fetch_env!(:dashboardhub, :amqp_url)
      on_exit(fn -> Application.put_env(:dashboardhub, :amqp_url, url) end)
      Application.put_env(:dashboardhub, :amqp_url, "amqp://127.0.0.1:1")
      down = %{status: "2", message: "Internal Server Error", body: nil}

      assert request(@api, :create, [dashboard("a", "", [])]) == down
      assert %{status: "0"} = request(@api, :get, ["a"])
      assert %{status: "3"} = request(@api, :create, [dashboard("a", "", [])])

      assert request(@api, :update, ["a", dashboard("b", "", [])]) == down
      assert %{status: "0"} = request(@api, :get, ["b"])

      assert request(@api, :delete, ["b"]) == down
      assert %{status: "5"} = request(@api, :get, ["b"])
    end
  end

  test "events over the connection that stays open", context do
    id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    dashboard = %{id: id, org_id: org()}

    for {module, key} <- [
          {Events.DashboardCreated, "created"},
          {Events.DashboardUpdated, "updated"},
          {Events.DashboardDeleted, "deleted"}
        ] do
      assert module.publish(dashboard) == {:ok, nil}
      {payload, %{routing_key: ^key}} = next(context)
      assert [{1, ^id}, {2, _org}, {3, time}] = fields(payload)
      assert [{1, seconds}] = fields(time)
      assert_in_delta seconds, System.os_time(:second), 5
    end
  end

  defp assert_event(context, key, id) do
    {payload, properties} = next(context)

    assert %{
             exchange: @exchange,
             routing_key: ^key,
             persistent: true,
             content_type: :undefined,
             headers: :undefined
           } = properties

    org = org()
    assert [{1, ^id}, {2, ^org}, {3, time}] = fields(payload)
    assert [{1, seconds}, {2, nanos}] = fields(time)
    assert_in_delta seconds, System.os_time(:second), 5
    assert nanos in 1_000..999_999_000 and rem(nanos, 1_000) == 0
  end

  defp next(%{channel: channel, queue: queue} = context, tries \\ 50) do
    case AMQP.Basic.get(channel, queue, no_ack: true) do
      {:ok, payload, properties} ->
        {payload, properties}

      {:empty, _} when tries == 0 ->
        nil

      {:empty, _} ->
        Process.sleep(20)
        next(context, tries - 1)
    end
  end
end
