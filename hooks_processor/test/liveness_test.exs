defmodule HooksProcessor.LivenessTest do
  @moduledoc """
  The page of the liveness probe finds the processes by the names of the supervisor's children.
  A name that changes would restart healthy pods for ever.
  """

  use ExUnit.Case

  alias HooksProcessor.EctoRepo
  alias HooksProcessor.Hooks.Processing.{Resurrector, WorkersSupervisor}
  alias HooksProcessor.RabbitMQConsumer
  alias HooksProcessor.Supervisor, as: AppSupervisor

  setup do
    for child <- [WorkersSupervisor, Resurrector] do
      assert {:ok, _} = Supervisor.start_child(AppSupervisor, {child, []})
    end

    on_exit(fn ->
      for child <- [WorkersSupervisor, Resurrector] do
        Supervisor.terminate_child(AppSupervisor, child)
        Supervisor.delete_child(AppSupervisor, child)
      end
    end)
  end

  test "all processes are running" do
    assert ping() == {200, "pong"}
  end

  for {id, name} <- [
        {EctoRepo, "EctoRepo"},
        {RabbitMQConsumer, "RabbitMQConsumer"},
        {WorkersRegistry, "WorkersRegistry"},
        {WorkersSupervisor, "WorkersSupervisor"},
        {Resurrector, "Resurrector"}
      ] do
    test "#{name} isn't running" do
      close_channel(unquote(id))
      assert :ok = Supervisor.terminate_child(AppSupervisor, unquote(id))
      assert {502, "Some workers are not running. Running workers: " <> names} = ping()
      assert {:ok, _} = Supervisor.restart_child(AppSupervisor, unquote(id))

      running = String.split(names, ", ")

      expected = [
        "EctoRepo",
        "GRPC.Server.Supervisor",
        "HealthCheck.HTTP",
        "RabbitMQConsumer",
        "Resurrector",
        "SentryEventSupervisor",
        "WorkersRegistry",
        "WorkersSupervisor"
      ]

      assert Enum.sort(running) == List.delete(expected, unquote(name))
      assert ping() == {200, "pong"}
    end
  end

  # The broker keeps sending messages to a stopped consumer while its channel is open
  defp close_channel(RabbitMQConsumer) do
    children = Supervisor.which_children(AppSupervisor)
    {_id, pid, _type, _modules} = List.keyfind(children, RabbitMQConsumer, 0)
    %{channel: channel} = :sys.get_state(pid)
    on_exit(fn -> if Process.alive?(channel.pid), do: AMQP.Channel.close(channel) end)
  end

  defp close_channel(_id), do: :ok

  # Without a client library, as the probe does it
  defp ping do
    {:ok, socket} = :gen_tcp.connect(~c"localhost", 4000, [:binary, active: false])
    :ok = :gen_tcp.send(socket, "GET /health_check/ping HTTP/1.1\r\nhost: localhost\r\nconnection: close\r\n\r\n")
    answer = read(socket, "")
    [head, body] = String.split(answer, "\r\n\r\n", parts: 2)
    ["HTTP/1.1", status | _] = String.split(head, " ")

    {String.to_integer(status), body}
  end

  defp read(socket, answer) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, data} -> read(socket, answer <> data)
      {:error, :closed} -> answer
    end
  end
end
