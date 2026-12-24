defmodule Notifications.Workers.Coordinator.NeighboursTest do
  @moduledoc "An event is tried again only if its handler raises."

  use Notifications.DataCase
  import Mock

  alias InternalApi.{Organization, Plumber, PlumberWF, Projecthub, RBAC, RepoProxy}
  alias InternalApi.ResponseStatus
  alias Notifications.Models.{Notification, Pattern, Rule}
  alias Notifications.Workers.Coordinator.PipelineFinished
  alias Notifications.Workers.Slack

  @org_id Ecto.UUID.generate()

  setup do
    insert_rule()
    ok = %ResponseStatus{code: :OK}

    GrpcMock.stub(PipelinesMock, :describe, fn _, _ ->
      %Plumber.DescribeResponse{
        response_status: %Plumber.ResponseStatus{code: :OK},
        pipeline: %Plumber.Pipeline{branch_name: "main", yaml_file_name: "semaphore.yml"}
      }
    end)

    GrpcMock.stub(ProjectServiceMock, :describe, fn _, _ ->
      status = %Projecthub.ResponseMeta.Status{code: :OK}
      metadata = %Projecthub.Project.Metadata{id: "p", org_id: @org_id, name: "web"}

      %Projecthub.DescribeResponse{
        metadata: %Projecthub.ResponseMeta{status: status},
        project: %Projecthub.Project{metadata: metadata}
      }
    end)

    GrpcMock.stub(RepoProxyMock, :describe, fn _, _ ->
      %RepoProxy.DescribeResponse{status: ok, hook: %RepoProxy.Hook{}}
    end)

    GrpcMock.stub(WorkflowMock, :describe, fn _, _ ->
      status = %InternalApi.Status{code: :OK}
      %PlumberWF.DescribeResponse{status: status, workflow: %PlumberWF.WorkflowDetails{}}
    end)

    GrpcMock.stub(OrganizationMock, :describe, fn _, _ ->
      %Organization.DescribeResponse{status: ok, organization: %Organization.Organization{}}
    end)

    GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
      %RBAC.ListUserPermissionsResponse{permissions: ["project.view"]}
    end)

    :ok
  end

  test "the message is sent when every service answers" do
    assert handle() == {:handled, 1}
  end

  for {name, setting} <- [
        {"the permissions", :rbac_endpoint},
        {"the project", :projecthub_endpoint}
      ] do
    test "it raises when nobody listens at the service with #{name}" do
      with_endpoint(unquote(setting), "localhost:1", fn -> assert handle() == {:raised, 0} end)
    end
  end

  test "it raises when a service answers with an error" do
    GrpcMock.stub(ProjectServiceMock, :describe, fn _, _ ->
      raise GRPC.RPCError, status: :unavailable, message: "down"
    end)

    assert handle() == {:raised, 0}
  end

  test "a service that drops the connection doesn't hold up the next event" do
    {:ok, listener} = :gen_tcp.listen(0, active: false)
    {:ok, port} = :inet.port(listener)

    spawn_link(fn ->
      Enum.each(Stream.cycle([1]), fn _ ->
        with {:ok, socket} <- :gen_tcp.accept(listener), do: :gen_tcp.close(socket)
      end)
    end)

    with_endpoint(:projecthub_endpoint, "localhost:#{port}", fn ->
      {time, result} = :timer.tc(&handle/0)

      assert result == {:raised, 0}
      assert time < 10_000_000
    end)
  end

  test "a service has more than five seconds for the first word on a connection" do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false])
    {:ok, port} = :inet.port(listener)
    "localhost:" <> service_port = Application.fetch_env!(:notifications, :rbac_endpoint)

    spawn_link(fn ->
      {:ok, client} = :gen_tcp.accept(listener)
      Process.sleep(6_000)
      service_port = String.to_integer(service_port)
      {:ok, service} = :gen_tcp.connect({127, 0, 0, 1}, service_port, [:binary])
      :ok = :inet.setopts(client, active: true)
      forward(client, service)
    end)

    with_endpoint(:rbac_endpoint, "localhost:#{port}", fn ->
      assert handle() == {:handled, 1}
    end)
  end

  defp forward(client, service) do
    receive do
      {:tcp, ^client, data} -> :gen_tcp.send(service, data)
      {:tcp, ^service, data} -> :gen_tcp.send(client, data)
    end

    forward(client, service)
  end

  defp handle do
    event = Plumber.PipelineEvent.encode(%Plumber.PipelineEvent{pipeline_id: "p"})

    with_mock Slack, publish: fn _, _, _, _ -> :ok end do
      result =
        try do
          PipelineFinished.handle_message(event)
          :handled
        rescue
          _ -> :raised
        end

      {result, length(call_history(Slack))}
    end
  end

  defp with_endpoint(setting, endpoint, function) do
    before = Application.fetch_env!(:notifications, setting)
    Application.put_env(:notifications, setting, endpoint)
    function.()
    Application.put_env(:notifications, setting, before)
  end

  defp insert_rule do
    notification =
      Repo.insert!(%Notification{
        org_id: @org_id,
        creator_id: Ecto.UUID.generate(),
        name: "n",
        spec: %{}
      })

    rule =
      Repo.insert!(%Rule{
        org_id: @org_id,
        notification_id: notification.id,
        name: "r",
        slack: %{"endpoint" => "https://example.com", "channels" => []}
      })

    for type <- ["project", "branch", "pipeline", "result"],
        do: Repo.insert!(Pattern.new(@org_id, rule.id, "//", type))
  end
end
