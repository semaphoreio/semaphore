defmodule PublicAPI.Schemas.NamePatternsTest do
  @moduledoc """
  Which names each schema takes, and the pattern that the API description shows for it.
  """
  use ExUnit.Case, async: true

  alias PublicAPI.Schemas

  @long String.duplicate("a", 5_000)

  @names [
    {Schemas.Common.Name, "\\A(?!-)[a-z0-9\\-]+\\z",
     ["a", "0", "my-name", "a-", "a--b", "123", "x1-y2", "main", "z", @long],
     ["", "-a", "My-name", "my_name", "my.name", "a b", "name\n", "\nname", "é", "a/b", "name "]},
    {Schemas.Common.NullableName, "\\A(?!-)[a-z0-9\\-]+\\z",
     ["a", "0", "my-name", "a-", "a--b", "123", "x1-y2", "main", "z", @long],
     ["", "-a", "My-name", "my_name", "my.name", "a b", "name\n", "\nname", "é", "a/b", "name "]},
    {Schemas.DeploymentTargets.Name, "^[A-Za-z0-9_\\.\\-]+$",
     ["a", "0", "My-Name", "my_name", "my.name", "-a", "...", "name\n", "_", @long],
     ["", "a b", "a/b", "\nname", "na\nme", "name\r\n", "name\n\n", "é", "tête", "a@b", "a:b"]},
    {Schemas.Projects.Name, "\\A[\\w\\-\\.]+\\z",
     ["a", "0", "My-Name", "my_name", "my.name", "-a", "...", "_", "tête", "menú", @long],
     ["", "a b", "a/b", "name\n", "\nname", "é", "été", "über", "a@b", "a:b", "日本"]},
    {Schemas.Secrets.Name, "^[@: -._a-zA-Z0-9]+$",
     ["a", "0", "My name", "a@b:c", "a!b", "a'b(c)", "-._", " ", "name\n", "a#b,c+d", @long],
     ["", "a/b", "a;b", "a=b", "a\tb", "\nname", "name\n\n", "é", "a~b", "a[b]", "a|b"]}
  ]

  for {schema, pattern, good, bad} <- @names do
    @schema schema
    @pattern pattern

    for name <- good do
      @name name
      test "#{inspect(schema)} takes #{inspect(String.slice(name, 0, 20))}" do
        assert {:ok, @name} = OpenApiSpex.Cast.cast(@schema.schema(), @name)
      end
    end

    for name <- bad do
      @name name
      test "#{inspect(schema)} refuses #{inspect(name)}" do
        assert {:error, [error | _]} = OpenApiSpex.Cast.cast(@schema.schema(), @name)

        if @name != "" or @schema != Schemas.Secrets.Name do
          assert OpenApiSpex.Cast.Error.message(error) ==
                   "Invalid format. Expected ~r/#{@pattern}/"
        end
      end
    end

    test "#{inspect(schema)} is described with its pattern" do
      described = @schema.schema() |> OpenApiSpex.OpenApi.to_map() |> Jason.encode!()

      assert Jason.decode!(described)["pattern"] == @pattern
    end
  end
end
