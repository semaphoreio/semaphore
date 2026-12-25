defmodule Projecthub.Events.MessagesTest do
  @moduledoc """
  What other services receive from the broker.
  """
  use Projecthub.DataCase

  alias InternalApi.Projecthub, as: API
  alias InternalApi.Repository.{DeleteResponse, DescribeManyResponse, Repository}
  alias Projecthub.Events
  alias Projecthub.Models.Project
  alias Support.RawService

  @exchange "project_exchange"

  setup do
    {:ok, connection} = AMQP.Connection.open(Application.fetch_env!(:projecthub, :amqp_url))
    on_exit(fn -> AMQP.Connection.close(connection) end)
    {:ok, channel} = AMQP.Channel.open(connection)

    :ok = AMQP.Exchange.declare(channel, @exchange, :direct, durable: true)
    {:ok, %{queue: queue}} = AMQP.Queue.declare(channel, "", exclusive: true)

    for key <- ["created", "updated", "deleted", "soft_deleted", "restored"] do
      :ok = AMQP.Queue.bind(channel, queue, @exchange, routing_key: key)
    end

    project = %Project{id: Ecto.UUID.generate(), organization_id: Ecto.UUID.generate()}

    %{channel: channel, queue: queue, project: project}
  end

  test "each change of a project has its own routing key", context do
    project = context.project

    for {key, module, publish} <- [
          {"created", API.ProjectCreated,
           fn ->
             Events.ProjectCreated.publish(%{project_id: project.id, organization_id: project.organization_id})
           end},
          {"updated", API.ProjectUpdated, fn -> Events.ProjectUpdated.publish(project) end},
          {"deleted", API.ProjectDeleted, fn -> Events.ProjectDeleted.publish(project) end},
          {"soft_deleted", API.ProjectDeleted, fn -> Events.ProjectDeleted.publish(project, soft_delete: true) end},
          {"restored", API.ProjectRestored, fn -> Events.ProjectRestored.publish(project) end}
        ] do
      now = DateTime.to_unix(DateTime.utc_now())
      assert publish.() == {:ok, nil}

      {payload, properties} = receive_message(context)
      assert {key, @exchange} == {properties.routing_key, properties.exchange}
      assert {key, true} == {key, properties.persistent}
      assert {key, :undefined} == {key, properties.content_type}
      assert {key, :undefined} == {key, properties.headers}

      event = module.decode(payload)
      assert {key, project.id, project.organization_id} == {key, event.project_id, event.org_id}
      assert event.timestamp.seconds in now..(now + 5)
      assert event.timestamp.nanos == 0
    end
  end

  describe "a project" do
    setup do
      Support.FakeServices.stub_responses()
      {:ok, project} = Support.Factories.Project.create()
      %{project: project}
    end

    test "that is deleted, restored and deleted for good is announced each time", %{project: project} = context do
      repository_hub(project, {:ok, DeleteResponse.encode(%DeleteResponse{repository: %Repository{id: "r"}})})

      assert {:ok, nil} = Project.soft_destroy(project, %{id: project.creator_id})
      assert {_payload, %{routing_key: "soft_deleted"}} = receive_message(context)

      {:ok, deleted} = Project.find(project.id, true)
      assert {:ok, _project} = Project.restore(deleted)
      assert {_payload, %{routing_key: "restored"}} = receive_message(context)

      assert {:ok, nil} = Project.hard_destroy(project, project.creator_id)
      assert {payload, %{routing_key: "deleted"}} = receive_message(context)
      assert API.ProjectDeleted.decode(payload).project_id == project.id
      assert Repo.get(Project, project.id) == nil
    end

    test "stays when its repository can't be deleted", %{project: project} = context do
      for answer <- [{:error, 14, "busy"}, {:error, 5, "gone"}, :close] do
        repository_hub(project, answer)

        assert {:error, %GRPC.RPCError{}} = Project.hard_destroy(project, project.creator_id)
        assert Repo.get(Project, project.id) != nil
      end

      Process.sleep(200)
      assert {:empty, _info} = AMQP.Basic.get(context.channel, context.queue, no_ack: true)
    end
  end

  defp repository_hub(project, answer) do
    repositories = [%Repository{id: "r", project_id: project.id}]

    RawService.use_address(
      :repositoryhub_grpc_endpoint,
      RawService.start(fn
        "DescribeMany", _request ->
          {:ok, DescribeManyResponse.encode(%DescribeManyResponse{repositories: repositories})}

        name, _request when name in ["Delete", "ClearExternalData"] ->
          answer
      end)
    )
  end

  defp receive_message(context, attempts \\ 50)

  defp receive_message(%{channel: channel, queue: queue} = context, attempts) do
    case AMQP.Basic.get(channel, queue, no_ack: true) do
      {:ok, payload, properties} ->
        {payload, properties}

      {:empty, _info} when attempts > 0 ->
        Process.sleep(50)
        receive_message(context, attempts - 1)
    end
  end
end
