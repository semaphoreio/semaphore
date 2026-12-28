defmodule Block.Application do
  # See http://elixir-lang.org/docs/stable/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  require Logger

  def start(_type, _args) do
    Logger.info("Running block in #{get_env()} environment")

    # See http://elixir-lang.org/docs/stable/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Block.Supervisor, max_restarts: 1000]
    get_env() |> children() |> Supervisor.start_link(opts)
  end

  def children(:test) do
    [
      Block.EctoRepo
    ]
  end

  def children(_), do: Enum.concat(children(:test), children_())

  def children_ do
    [
      Block.Sup.STM,
      %{
        id: Block.Tasks.TaskEventsConsumer,
        start: {Block.Tasks.TaskEventsConsumer, :start_link, []}
      }
    ]
  end

  defp get_env do
    Application.get_env(:ppl, :environment) || Application.get_env(:block, :environment)
  end
end
