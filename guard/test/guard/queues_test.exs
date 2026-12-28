defmodule Guard.QueuesTest do
  @moduledoc """
  The queues that survive a deploy, and the events that other services read. The consumers here
  are the ones that the application starts, on their real queues.
  """

  use Guard.RepoCase, async: false

  import Support.Wire, only: [int: 2, string: 2]

  alias Guard.Events
  alias Support.Wire

  @consumers [
    {"organization_exchange", "blocked", "guard.organization_suspened"},
    {"organization_exchange", "unblocked", "guard.organization_unsuspened"}
  ]

  setup do
    {:ok, connection} = AMQP.Connection.open(Application.get_env(:guard, :amqp_url))
    {:ok, channel} = AMQP.Channel.open(connection)
    on_exit(fn -> AMQP.Connection.close(connection) end)

    {:ok, channel: channel, user: Ecto.UUID.generate(), org: Ecto.UUID.generate()}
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

    for exchange <- ["feature_exchange", "instance_config_exchange"] do
      assert :ok = AMQP.Exchange.declare(channel, exchange, :direct, durable: true)
    end
  end

  # Whoever is blocked can't sign in, so both events have to arrive.
  test "an organization is blocked and unblocked by events", %{channel: channel, org: org} do
    blocked = string(1, org) <> int(3, 1) <> string(90, "later")

    :ok = AMQP.Basic.publish(channel, "organization_exchange", "blocked", blocked)
    assert eventually(fn -> Guard.Store.Suspension.exists?(org) end)

    :ok = AMQP.Basic.publish(channel, "organization_exchange", "unblocked", string(1, org))
    assert eventually(fn -> not Guard.Store.Suspension.exists?(org) end)
  end

  test "a changed setting of a git provider leaves the cache", %{channel: channel} do
    for {type, name} <- [{1, "github"}, {3, "bitbucket"}, {4, "gitlab"}] do
      key = "#{name}_credentials"
      Cachex.put(:config_cache, key, "value")
      :ok = AMQP.Basic.publish(channel, "instance_config_exchange", "modified", int(1, type))
      assert {name, eventually(fn -> Cachex.get!(:config_cache, key) == nil end)} == {name, true}
    end
  end

  # Other services read these events, so the exchange, the key and the fields are fixed.
  test "events go to their exchange", %{channel: channel, user: user, org: org} do
    time = ~U[2024-01-05 10:00:00.123456Z]
    organizations = "organization_exchange"
    favorite_bytes = string(1, user) <> string(2, org) <> string(3, "f") <> int(4, 2)
    favorite = InternalApi.User.Favorite.decode(favorite_bytes)
    work_user = %{id: user, email: "new@example.com"}

    for {exchange, key, publish, fields} <- [
          {"user_exchange", "created", fn -> Events.UserCreated.publish(user, true) end,
           [{1, user}, {2, :now}, {3, 1}]},
          {"user_exchange", "created", fn -> Events.UserCreated.publish(user, false) end,
           [{1, user}, {2, :now}]},
          {"user_exchange", "user_updated",
           fn -> Events.UserUpdated.publish(user, "user_exchange") end, [{1, user}, {2, :now}]},
          {"user_exchange", "deleted",
           fn -> Events.UserDeleted.publish(user, "user_exchange", "deleted") end,
           [{1, user}, {2, :now}]},
          {"user_exchange", "work_email_added",
           fn -> Events.WorkEmailAdded.publish(work_user, "old@example.com", "user_exchange") end,
           [{1, user}, {2, :now}, {3, "old@example.com"}, {4, "new@example.com"}]},
          {"user_exchange", "favorite_created",
           fn -> Events.FavoriteCreated.publish(favorite, "user_exchange") end,
           [{1, favorite_bytes}, {2, :now}]},
          {"user_exchange", "favorite_deleted",
           fn -> Events.FavoriteDeleted.publish(favorite, "user_exchange") end,
           [{1, favorite_bytes}, {2, :now}]},
          {"user_exchange", "user_joined_organization",
           fn -> Events.UserJoinedOrganization.publish(user, org, time) end,
           [{1, user}, {2, org}, {3, int(1, 1_704_448_800)}]},
          {"guard_exchange", "role_assigned",
           fn -> Events.Authorization.publish("role_assigned", user, org) end,
           [{1, org}, {3, user}, {4, :now}]},
          {"instance_config_exchange", "modified", fn -> Events.ConfigModified.publish(1) end,
           [{1, 1}, {2, :now}]},
          {organizations, "created", fn -> Events.OrganizationCreated.publish(org) end,
           [{1, org}, {2, :now}]},
          {organizations, "soft_deleted",
           fn -> Events.OrganizationDeleted.publish(org, type: :soft_delete) end,
           [{1, org}, {2, :now}]},
          {organizations, "deleted",
           fn -> Events.OrganizationDeleted.publish(org, type: :hard_delete) end,
           [{1, org}, {2, :now}]},
          {organizations, "restored", fn -> Events.OrganizationRestored.publish(org) end,
           [{1, org}, {2, :now}]},
          {organizations, "blocked",
           fn -> Events.OrganizationBlocked.publish(org, :ACCOUNT_AT_RISK) end,
           [{1, org}, {2, :now}, {3, 1}]},
          {organizations, "unblocked", fn -> Events.OrganizationUnblocked.publish(org) end,
           [{1, org}, {2, :now}]},
          {organizations, "suspension_created",
           fn -> Events.OrganizationSuspensionCreated.publish(org, :VIOLATION_OF_TOS) end,
           [{1, org}, {2, :now}, {3, 2}]},
          {organizations, "suspension_removed",
           fn -> Events.OrganizationSuspensionRemoved.publish(org, :INSUFFICIENT_FUNDS) end,
           [{1, org}, {2, :now}]}
        ] do
      queue = listen(channel, exchange, key)
      before = System.os_time(:second)
      publish.()

      assert {key, eventually(fn -> AMQP.Queue.message_count(channel, queue) == 1 end)} ==
               {key, true}

      {:ok, payload, meta} = AMQP.Basic.get(channel, queue, no_ack: true)
      assert %{exchange: ^exchange, routing_key: ^key} = meta

      sent = for {field, value} <- Wire.fields(payload), do: {field, now?(value, before)}
      assert {key, sent} == {key, fields}
    end
  end

  test "an event with a key that nobody knows isn't sent", %{user: user, org: org} do
    assert Events.Authorization.publish("other", user, org) == {:error, "other"}
  end

  # A time that the event takes from the clock is only compared with the clock.
  defp now?(value, before) when is_binary(value) and byte_size(value) < 36 and value != "" do
    case Wire.fields(value) do
      [{1, seconds} | _nanos] when is_integer(seconds) and seconds >= before -> :now
      _ -> value
    end
  rescue
    _not_a_message -> value
  end

  defp now?(value, _before), do: value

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
