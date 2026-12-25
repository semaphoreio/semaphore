defmodule Projecthub.Models.ProjectBlankTextTest do
  use Projecthub.DataCase

  alias Projecthub.Models.Project

  @blank ["", " ", "  ", "\n", " \t\n"]
  @text_fields [:description, :allowed_secrets, :allowed_contributors, :state, :state_reason]

  test "stores blank text as it is, and an empty text as the default" do
    project = %Project{
      name: "a",
      description: "before",
      allowed_secrets: "before",
      allowed_contributors: "before",
      state: "before",
      state_reason: "before"
    }

    for field <- @text_fields, text <- @blank do
      default = Map.get(%Project{}, field)
      expected = if text == "", do: default, else: text

      assert {field, text, expected} == {field, text, changeset(project, %{field => text}) |> get_field(field)}
    end
  end

  test "keeps the spaces around a text" do
    for field <- @text_fields do
      assert %Project{} |> changeset(%{field => "  a b \n"}) |> get_field(field) == "  a b \n"
    end
  end

  test "requires a name" do
    for name <- @blank ++ [nil] do
      assert "can't be blank" in errors_on(changeset(%Project{}, %{name: name})).name
    end
  end

  test "requires the owner and the organization" do
    for field <- [:creator_id, :organization_id], value <- @blank ++ [nil] do
      assert Map.fetch!(errors_on(changeset(%Project{}, %{field => value})), field) == ["can't be blank"]
    end
  end

  defp changeset(project, params), do: Project.changeset(project, params)
end
