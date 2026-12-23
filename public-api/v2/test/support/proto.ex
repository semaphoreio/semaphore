defmodule Support.Proto do
  @moduledoc """
  Builds messages with nested messages from plain maps, and plain maps from messages.
  """

  def deep_new!(params, module) when is_atom(module), do: deep_new!(module, params)
  def deep_new!(_module, message = %_{}), do: message

  def deep_new!(module, params) do
    props = module.__message_props__()

    fields =
      for {name, value} <- params, tag = props.field_tags[name], value != nil do
        {name, field(props.field_props[tag], value)}
      end

    struct!(module, fields)
  end

  def to_map!(messages) when is_list(messages), do: Enum.map(messages, &to_map!/1)

  def to_map!(message = %module{}) do
    Map.new(module.__message_props__().field_tags, fn {name, _tag} ->
      {name, message |> Map.fetch!(name) |> to_map!()}
    end)
  end

  def to_map!(value), do: value

  defp field(%{map?: true}, value), do: value

  defp field(%{embedded?: true, repeated?: true, type: type}, values),
    do: Enum.map(values, &deep_new!(type, &1))

  defp field(%{embedded?: true, type: type}, value), do: deep_new!(type, value)
  defp field(_props, value), do: value
end
