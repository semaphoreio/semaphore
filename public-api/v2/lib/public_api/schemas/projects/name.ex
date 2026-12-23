defmodule PublicAPI.Schemas.Projects.Name do
  @moduledoc """
  Schema for a secret name
  """
  use PublicAPI.SpecHelpers.Schema

  defmodule Validator do
    @moduledoc """
    Takes the names that earlier Erlang versions took. The pattern is matched byte by byte, and
    before Erlang 28 `\\w` was also true for the bytes that are letters in Latin-1.
    """
    alias OpenApiSpex.Cast

    def cast(ctx = %Cast{value: value}) do
      if is_binary(value) and Regex.match?(pattern(), value),
        do: Cast.ok(ctx),
        else: Cast.cast(%{ctx | schema: %{ctx.schema | "x-validate": nil}})
    end

    defp pattern, do: ~r/\A[\w\-\.\xAA\xB5\xBA\xC0-\xD6\xD8-\xF6\xF8-\xFF]+\z/
  end

  OpenApiSpex.schema(%{
    title: "Project.Name",
    type: :string,
    description: "Project name must match the regex",
    example: "my-project",
    minLength: 1,
    pattern: ~r/\A[\w\-\.]+\z/,
    "x-validate": __MODULE__.Validator
  })
end
