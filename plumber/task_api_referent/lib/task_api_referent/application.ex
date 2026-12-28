defmodule TaskApiReferent.Application do
  @moduledoc false

  use Application

  def start(_type, _args) do
    # FIXME
    Application.stop(:watchman)
    Application.ensure_all_started(:watchman)

    services = [
      TaskApiReferent.Grpc.Server,
      TaskApiReferent.Grpc.HealthCheck,
    ]

    children = [
      {GRPC.Server.Supervisor, servers: services, port: 50_051, start_server: true},
      worker(TaskApiReferent.Agent.Task),
      worker(TaskApiReferent.Agent.Job),
      worker(TaskApiReferent.Agent.Command)
    ]

    opts = [strategy: :one_for_one, name: TaskApiReferent.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp worker(module), do: %{id: module, start: {module, :start_link, []}}
end
