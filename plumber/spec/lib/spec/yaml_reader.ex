defmodule SemaphoreYamlSpec.YamlReader do
  @moduledoc """
  Reads pipeline files and the schemas for them. If there are several documents in a file, the
  last one counts.

  Errors are raised or thrown the way the parser does it, because users see them in that form.
  """

  @parser_options [
    detailed_constr: true,
    str_node_as_binary: true,
    keep_duplicate_keys: true,
    schema: :core
  ]

  def read_string(yaml), do: yaml |> :yamerl_constr.string(@parser_options) |> last_document()

  def read_file(path), do: path |> :yamerl_constr.file(@parser_options) |> last_document()

  defp last_document(documents), do: documents |> List.last() |> YamlElixir.Mapper.process([])
end
