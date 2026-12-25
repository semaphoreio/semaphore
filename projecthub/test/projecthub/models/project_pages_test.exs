defmodule Projecthub.Models.ProjectPagesTest do
  use Projecthub.DataCase

  alias Projecthub.Models.Project

  @org "11111111-2222-3333-4444-555555555555"

  setup do
    Support.FakeServices.stub_responses()

    for name <- ["a", "b", "c", "d", "tête"] do
      {:ok, _} = Support.Factories.Project.create_with_repo(%{organization_id: @org, name: name})
    end

    :ok
  end

  test "go forward and back" do
    assert %{entries: first, metadata: %{after: next, before: nil}} = page("", :NEXT)
    assert names(first) == ["a", "b"]

    assert %{entries: second, metadata: %{after: last, before: previous}} = page(next, :NEXT)
    assert names(second) == ["c", "d"]

    assert %{entries: third, metadata: %{after: nil}} = page(last, :NEXT)
    assert names(third) == ["tête"]

    assert %{entries: back} = page(previous, :PREVIOUS)
    assert names(back) == ["a", "b"]
  end

  # Clients keep a token between two requests, so one of an older version has to work
  test "can be asked for with a token from before" do
    token = "g3QAAAACZAAEbmFtZW0AAAABYmQAD29yZ2FuaXphdGlvbl9pZG0AAAAkMTExMTExMTEtMjIyMi0zMzMzLTQ0NDQtNTU1NTU1NTU1NTU1"

    assert %{entries: entries} = page(token, :NEXT)
    assert names(entries) == ["c", "d"]
  end

  defp page(token, direction), do: Project.list_per_page_with_cursor(@org, token, direction, 2)

  defp names(projects), do: Enum.map(projects, & &1.name)
end
