defmodule Rbac.QueuesTest do
  @moduledoc """
  The queues that survive a deploy, and the messages that go through them. The consumers here
  are the ones that the application starts, on their real queues.
  """

  use Rbac.RepoCase

  alias InternalApi.Projecthub.ProjectCreated
  alias Rbac.Events
  alias Support.Wire

  @consumers [
    {"organization_exchange", "created", "guard.organization_created"},
    {"organization_exchange", "deleted", "guard.organization_deleted"},
    {"project_exchange", "created", "guard.project_creator"},
    {"project_exchange", "deleted", "guard.project_destroyer"},
    {"user_exchange", "created", "guard.user_creator"},
    {"user_exchange", "deleted", "guard.user_deleted"},
    {"user_exchange", "updated", "guard.user_updater"},
    {"user_exchange", "user_joined_organization", "guard.user_joined_organization"},
    {"user_exchange", "user_left_organization", "guard.user_left_organization"}
  ]

  setup do
    {:ok, connection} = AMQP.Connection.open(Application.get_env(:rbac, :amqp_url))
    {:ok, channel} = AMQP.Channel.open(connection)
    on_exit(fn -> AMQP.Connection.close(connection) end)

    [user, org, project] = for _ <- 1..3, do: Ecto.UUID.generate()
    {:ok, channel: channel, user: user, org: org, project: project}
  end

  # The broker refuses a queue or an exchange that exists with other settings, so a changed
  # setting would stop the service at its first start.
  test "the queues keep their names and settings", %{channel: channel} do
    for {source, key, service} <- @consumers do
      queue = "#{service}.#{key}"

      retry = [
        {"x-dead-letter-exchange", :longstr, queue},
        {"x-dead-letter-routing-key", :longstr, key},
        {"x-message-ttl", :long, 10_000}
      ]

      declare = &AMQP.Queue.declare(channel, queue <> &1, durable: true, arguments: &2)

      # exactly one consumer reads the queue, so it exists and was not made by this test
      assert {:ok, %{queue: ^queue, consumer_count: 1}} = declare.("", [])
      assert {:ok, _} = AMQP.Queue.declare(channel, queue <> ".dead", passive: true)
      assert {:ok, _} = AMQP.Queue.declare(channel, queue <> ".delay.10", passive: true)
      assert {:ok, _} = declare.(".dead", [{"x-message-ttl", :long, 604_800_000}])
      assert {:ok, _} = declare.(".delay.10", retry)
      assert :ok = AMQP.Exchange.declare(channel, source, :direct, durable: true)
      assert :ok = AMQP.Exchange.declare(channel, queue, :direct, durable: true)
    end
  end

  test "a message that can't be handled waits in the queue for the next attempt", context do
    %{channel: channel, project: project} = context
    delayed = "guard.project_creator.created.delay.10"
    {:ok, _} = AMQP.Queue.purge(channel, delayed)

    GrpcMock.stub(ProjecthubMock, :describe, fn _, _ ->
      %InternalApi.Projecthub.DescribeResponse{
        metadata: Support.Factories.response_meta(:NOT_FOUND)
      }
    end)

    message = %ProjectCreated{project_id: project}
    bytes = Protobuf.encode(message)
    :ok = AMQP.Basic.publish(channel, "project_exchange", "created", bytes, persistent: true)

    assert eventually(fn -> AMQP.Queue.message_count(channel, delayed) == 1 end)
    assert {:ok, payload, meta} = AMQP.Basic.get(channel, delayed, no_ack: true)
    assert ProjectCreated.decode(payload) == message
    assert {"retry_count", :long, 1} in meta.headers
    assert meta.persistent
  end

  # Other services read these events, so the exchange, the key and the fields are fixed.
  test "events go to their exchange as persistent messages", context do
    %{channel: channel, user: user, org: org, project: project} = context
    time = ~U[2024-01-05 10:00:00.123456Z]
    timestamp = {:timestamp, 1_704_448_800}

    audit =
      Events.Audit.create_event(%{
        resource: :Okta,
        operation: :Added,
        user_id: user,
        org_id: org,
        description: "d",
        operation_id: "i",
        metadata: ~s({"a":"b"}),
        medium: :API
      })

    for {exchange, key, publish, fields} <- [
          {"user_exchange", "created", fn -> Events.UserCreated.publish(user, true) end,
           [{1, user}, {2, :timestamp}, {3, 1}]},
          {"user_exchange", "created", fn -> Events.UserCreated.publish(user, false) end,
           [{1, user}, {2, :timestamp}]},
          {"user_exchange", "user_updated",
           fn -> Events.UserUpdated.publish(user, "user_exchange") end,
           [{1, user}, {2, :timestamp}]},
          {"user_exchange", "user_joined_organization",
           fn -> Events.UserJoinedOrganization.publish(user, org, time) end,
           [{1, user}, {2, org}, {3, timestamp}]},
          {"user_exchange", "user_left_organization",
           fn -> Events.UserLeftOrganization.publish(user, org, time) end,
           [{1, user}, {2, org}, {3, timestamp}]},
          {"rbac_exchange", "role_assigned",
           fn -> Events.Authorization.publish("role_assigned", user, org, project) end,
           [{1, org}, {2, project}, {3, user}, {4, :timestamp}]},
          {"audit", "log", fn -> Events.Audit.publish(audit) end,
           [{1, 17}, {3, user}, {4, org}, {7, "d"}, {8, ~s({"a":"b"})}] ++
             [{9, :timestamp}, {10, "i"}, {13, 1}]}
        ] do
      queue = listen(channel, exchange, key)
      before = System.os_time(:second)
      publish.()

      assert {key, eventually(fn -> AMQP.Queue.message_count(channel, queue) == 1 end)} ==
               {key, true}

      {:ok, payload, meta} = AMQP.Basic.get(channel, queue, no_ack: true)
      assert %{persistent: true, exchange: ^exchange, routing_key: ^key} = meta
      assert meta.headers == :undefined and meta.content_type == :undefined

      sent = payload |> Wire.fields() |> Enum.zip_with(fields, &read_time(&1, &2, before))
      assert {key, sent} == {key, fields}
    end

    # The consumer doesn't find the user of the two first events, so both wait for a retry.
    retried = "guard.user_creator.created.delay.10"
    assert eventually(fn -> AMQP.Queue.message_count(channel, retried) >= 2 end)
    {:ok, _} = AMQP.Queue.purge(channel, retried)
  end

  test "an event with a key that nobody knows isn't sent", %{user: user, org: org} do
    assert Events.Authorization.publish("other", user, org) == {:error, "other"}
  end

  # A time that the event takes from the clock is only compared with the clock.
  defp read_time({field, bytes}, {field, :timestamp}, before) do
    [{1, seconds} | _nanos] = Wire.fields(bytes)
    if seconds in before..System.os_time(:second), do: {field, :timestamp}, else: {field, seconds}
  end

  defp read_time({field, bytes}, {field, {:timestamp, _}}, _before) do
    [{1, seconds}] = Wire.fields(bytes)
    {field, {:timestamp, seconds}}
  end

  defp read_time(field, _expected, _before), do: field

  defp listen(channel, exchange, key) do
    :ok = AMQP.Exchange.declare(channel, exchange, :direct, durable: true)
    {:ok, %{queue: queue}} = AMQP.Queue.declare(channel, "", exclusive: true)
    :ok = AMQP.Queue.bind(channel, queue, exchange, routing_key: key)
    queue
  end

  defp eventually(check, attempts \\ 100) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
