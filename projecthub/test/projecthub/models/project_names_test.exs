defmodule Projecthub.Models.ProjectNamesTest do
  use Projecthub.DataCase

  alias Projecthub.Models.Project

  # Names are checked byte by byte: a letter is accepted if all bytes of its encoding are word
  # characters in Latin-1.
  @accepted [
    "my-project",
    "my_project.v2",
    "0",
    "-",
    "...",
    "tête",
    "põe",
    "Perú",
    "maź",
    "źú",
    <<0xE4>>,
    <<0xAA, 0xB5, 0xBA, 0xC0, 0xD6, 0xD8, 0xF6, 0xF8, 0xFF>>
  ]

  @refused [
    "my project",
    "a/b",
    "a:b",
    "café",
    "avô",
    "Ý",
    "João",
    "naïve ",
    "straße",
    "größe",
    "Žut",
    "ć",
    "проект",
    "プロジェクト",
    "👍",
    "a\n",
    "\na",
    "a b",
    <<0xD7>>,
    <<0xF7>>,
    <<0xA0>>,
    <<0xBF>>
  ]

  test "accepts the same names as before" do
    for name <- @accepted, do: assert({name, true} == {name, changeset(name).valid?})
    for name <- @refused, do: assert({name, false} == {name, changeset(name).valid?})
  end

  test "knows for each byte whether it is a part of a word" do
    accepted = for byte <- 0..255, changeset(<<byte>>).valid?, do: byte

    assert accepted ==
             Enum.concat([
               [?-, ?.],
               ?0..?9,
               ?A..?Z,
               [?_],
               ?a..?z,
               [0xAA, 0xB5, 0xBA],
               0xC0..0xD6,
               0xD8..0xF6,
               0xF8..0xFF
             ])
  end

  test "explains which characters a name can have" do
    assert errors_on(changeset("my project")) == %{
             name: ["Project name can have only alphanumeric characters, underscore and dash"]
           }
  end

  test "creates, updates, deletes and restores a project with such a name" do
    for name <- ["tête", "põe", "Perú"] do
      {:ok, project} = Support.Factories.Project.create_with_repo(%{name: name})

      assert {:ok, %{description: "new"}} = Project.update_record(project, %{description: "new"})
      assert {:ok, nil} = Project.soft_destroy(project, %{id: project.creator_id})

      assert {:ok, deleted} = Project.find(project.id, true)
      assert deleted.name =~ ~r/\A#{name}-deleted-\d+\z/

      assert {:ok, restored} = Project.restore(deleted)
      assert {:ok, %{deleted_at: nil}} = Project.find(restored.id)
    end
  end

  defp changeset(name) do
    Project.changeset(%{name: name, organization_id: Ecto.UUID.generate(), creator_id: Ecto.UUID.generate()})
  end
end
