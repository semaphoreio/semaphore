defmodule Rbac.QueuesTest do
  @moduledoc """
  The queues that survive a deploy, and the messages that go through them. The consumers here
  are the ones that the application starts, on their real queues.
  """

  use ExUnit.Case
  use Rbac.RepoCase

  import Mock

  alias InternalApi.Organization
  alias InternalApi.Projecthub.ProjectDeleted
  alias InternalApi.ResponseStatus
  alias InternalApi.User.UserDeleted
  alias Rbac.Models.{ProjectAssignment, RoleAssignment}
  alias Rbac.Roles
  alias Support.Wire

  @consumers [
    {"organization_exchange", "created", "rbac.organization_created"},
    {"organization_exchange", "deleted", "rbac.organization_deleted"},
    {"project_exchange", "deleted", "rbac.project_deleted"},
    {"user_exchange", "deleted", "rbac.user_deleted"}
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

  test "a new organization gets its owner, once its data can be read", context do
    %{channel: channel, user: user, org: org} = context
    questions = :counters.new(1, [])

    GrpcMock.stub(OrganizationMock, :describe, fn request, _ ->
      assert request.org_id == org
      :counters.add(questions, 1, 1)

      if :counters.get(questions, 1) == 1,
        do: raise(GRPC.RPCError, status: :not_found, message: "not yet")

      %Organization.DescribeResponse{
        status: %ResponseStatus{code: :OK},
        organization: %Organization.Organization{org_id: org, owner_id: user}
      }
    end)

    message = %Organization.OrganizationCreated{org_id: org}
    publish(channel, "organization_exchange", "created", message)

    owner = Roles.Owner.role().id
    assert eventually(fn -> match?(%{role_id: ^owner}, role(user, org)) end)
    assert :counters.get(questions, 1) == 2
  end

  test "a message that can't be handled waits in the queue for the next attempt", context do
    %{channel: channel, org: org} = context
    delayed = "rbac.organization_created.created.delay.10"

    GrpcMock.stub(OrganizationMock, :describe, fn _, _ ->
      %Organization.DescribeResponse{status: %ResponseStatus{code: :BAD_PARAM}}
    end)

    message = %Organization.OrganizationCreated{org_id: org}
    publish(channel, "organization_exchange", "created", message)

    assert eventually(fn -> AMQP.Queue.message_count(channel, delayed) == 1 end)
    assert {:ok, payload, meta} = AMQP.Basic.get(channel, delayed, no_ack: true)
    assert Organization.OrganizationCreated.decode(payload) == message
    assert {"retry_count", :long, 1} in meta.headers
    assert meta.persistent
  end

  test "roles go away with their user, organization and project", context do
    %{channel: channel, user: user, org: org, project: project} = context
    other = Ecto.UUID.generate()

    messages = [
      {"user_exchange", %UserDeleted{user_id: user}, {false, false}},
      {"organization_exchange", %Organization.OrganizationDeleted{org_id: org}, {false, false}},
      {"project_exchange", %ProjectDeleted{project_id: project, org_id: org}, {true, false}}
    ]

    for {exchange, message, left} <- messages do
      for {user, org, project} <- [{user, org, project}, {other, other, other}] do
        {:ok, _} = give(user, org)
        ProjectAssignment.create(%{user_id: user, org_id: org, project_id: project})
      end

      publish(channel, exchange, "deleted", message)

      check = fn -> {role(user, org) != nil, assigned?(user, org, project)} == left end
      assert {exchange, eventually(check)} == {exchange, true}
      assert role(other, other) && assigned?(other, other, other)
      RoleAssignment.delete_by_org_and_user_id(org, user)
      RoleAssignment.delete_by_org_and_user_id(other, other)
    end
  end

  describe "events about changed roles" do
    test "go to the exchange as persistent messages", context do
      %{channel: channel, user: user, org: org, project: project} = context
      :ok = AMQP.Exchange.declare(channel, "rbac_exchange", :direct, durable: true)
      {:ok, %{queue: queue}} = AMQP.Queue.declare(channel, "", exclusive: true)

      for key <- ["role_assigned", "role_retracted"] do
        :ok = AMQP.Queue.bind(channel, queue, "rbac_exchange", routing_key: key)
        before = System.os_time(:second)
        assert Rbac.Events.publish(key, user, org, project) == :ok

        assert eventually(fn -> AMQP.Queue.message_count(channel, queue) == 1 end)
        {:ok, payload, meta} = AMQP.Basic.get(channel, queue, no_ack: true)

        assert %{persistent: true, exchange: "rbac_exchange", routing_key: ^key} = meta
        assert meta.headers == :undefined and meta.content_type == :undefined
        assert [{1, ^org}, {2, ^project}, {3, ^user}, {4, time}] = Wire.fields(payload)
        assert [{1, seconds} | _nanos] = Wire.fields(time)
        assert seconds in before..System.os_time(:second)
      end
    end

    test "a role is stored and answered also when the event can't be sent", context do
      %{user: user, org: org} = context
      subject = Wire.string(2, Wire.string(2, user))
      member = Roles.Member.role().id
      assignment = Wire.string(1, member) <> subject <> Wire.string(3, org)
      request = Wire.string(1, assignment) <> Wire.string(2, user)

      with_mock AMQP.Application, get_channel: fn _ -> {:error, :not_connected} end do
        assert Rbac.Events.publish("role_assigned", user, org) == :error
        assert %{status: "0", body: ""} = Wire.call("AssignRole", request)
      end

      assert %{role_id: ^member} = role(user, org)
    end
  end

  defp publish(channel, exchange, key, message) do
    :ok = AMQP.Basic.publish(channel, exchange, key, Protobuf.encode(message), persistent: true)
  end

  defp give(user, org) do
    RoleAssignment.create(%{user_id: user, org_id: org, role_id: Roles.Member.role().id})
  end

  defp role(user, org), do: RoleAssignment.get_by_user_and_org_id(user, org)

  defp assigned?(user, org, project) do
    ProjectAssignment.get_by_user_org_and_project_id(user, org, project) != nil
  end

  defp eventually(check, attempts \\ 100) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
