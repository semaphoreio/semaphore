defmodule Gofer.PlumberClient.RequestFormatter do
  @moduledoc """
  Module serves transform data in proto message format suitable for communication
  via gRPC with Plumber service.
  """

  alias InternalApi.Plumber.{ScheduleExtensionRequest, DescribeRequest}
  alias Gofer.Grpc.MessageBuilder
  alias Util.ToTuple

  # ScheduleExtension

  def form_schedule_extension_request(params) do
    params
    |> atom_keys()
    |> then(&MessageBuilder.build(ScheduleExtensionRequest, &1))
  end

  defp atom_keys(map) when is_map(map) do
    map |> Enum.map(fn {k, v} -> {to_atom(k), atom_keys(v)} end) |> Enum.into(%{})
  end

  defp atom_keys(list) when is_list(list) do
    list |> Enum.map(fn item -> atom_keys(item) end)
  end

  defp atom_keys(value), do: value

  defp to_atom(atom) when is_atom(atom), do: atom
  defp to_atom(string) when is_binary(string), do: String.to_atom(string)

  # Describe

  def form_describe_request(pipeline_id) when is_binary(pipeline_id) do
    %DescribeRequest{ppl_id: pipeline_id, detailed: false} |> ToTuple.ok()
  end

  def form_describe_request(_error),
    do: "Parameter pipeline_id must be a string." |> ToTuple.error()
end
