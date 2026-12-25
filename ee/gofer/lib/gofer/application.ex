defmodule Gofer.Application do
  @moduledoc false
  use Application

  @children [
    Gofer.EctoRepo,
    Gofer.Engines,
    Gofer.Grpc,
    Gofer.Cache,
    Gofer.Metrics
  ]

  def start(_type, _args) do
    children = for module <- @children, start_child?(module), do: child(module)

    Supervisor.start_link(children,
      strategy: :one_for_one,
      name: Gofer.Supervisor,
      max_restarts: 1000
    )
  end

  # A stop cuts off the work that still runs, so that its message is delivered again. A pool that
  # closes slowly answers it with errors.
  defp child(Gofer.EctoRepo),
    do: Supervisor.child_spec(Gofer.EctoRepo, shutdown: :brutal_kill)

  defp child(module), do: module

  defp start_child?(Gofer.EctoRepo), do: true
  defp start_child?(module), do: Application.fetch_env!(:gofer, to_config_key(module))

  defp to_config_key(module) do
    "start_#{module |> Module.split() |> List.last()}?"
    |> String.downcase()
    |> String.to_existing_atom()
  end
end
