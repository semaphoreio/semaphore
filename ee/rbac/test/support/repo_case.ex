# Helper module for setting up tests that can run DB queries concurrently
# withourh interfearing with each other
# https://hexdocs.pm/ecto/testing-with-ecto.html
defmodule Rbac.RepoCase do
  use ExUnit.CaseTemplate

  using do
    quote do
      import Rbac.RepoCase
    end
  end

  setup tags do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Rbac.Repo)
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Rbac.FrontRepo)

    unless tags[:async] do
      Ecto.Adapters.SQL.Sandbox.mode(Rbac.Repo, {:shared, self()})
      Ecto.Adapters.SQL.Sandbox.mode(Rbac.FrontRepo, {:shared, self()})

      # When the owner of a shared connection ends, tests without this case would no longer get
      # a connection. With the default mode restored, the order of the tests doesn't matter.
      on_exit(fn ->
        Ecto.Adapters.SQL.Sandbox.mode(Rbac.Repo, :auto)
        Ecto.Adapters.SQL.Sandbox.mode(Rbac.FrontRepo, :auto)
      end)
    end

    :ok
  end
end
