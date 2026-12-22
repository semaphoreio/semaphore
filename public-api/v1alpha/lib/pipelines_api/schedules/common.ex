defmodule PipelinesAPI.Schedules.Common do
  @moduledoc """
  Module collects common functions used in schedule related plugs
  """

  use Plug.Builder

  alias PipelinesAPI.Pipelines.Common, as: RespCommon
  alias PipelinesAPI.PeriodicSchedulerClient

  # Apply: the scheduler reads only the definition, so the project it names is authorized,
  # and a definition that names an existing schedule must name that schedule's project.
  def get_project_id(conn, _opts) do
    {project_name, periodic_id} = definition_identifiers(conn.params["yml_definition"])

    conn =
      %{"project_name" => project_name}
      |> PeriodicSchedulerClient.get_project_id(conn)
      |> process_response(conn)

    if conn.halted, do: conn, else: check_periodic_project(conn, periodic_id)
  end

  # Describe, delete and run now act on the schedule in the path, so its project is authorized.
  def get_periodic_project_id(conn, _opts) do
    %{"periodic_id" => conn.params["periodic_id"]}
    |> PeriodicSchedulerClient.get_project_id(conn)
    |> process_response(conn)
  end

  defp process_response({:ok, project_id}, conn) when is_binary(project_id) do
    Plug.Conn.assign(conn, :project_id, project_id)
  end

  defp process_response(error, conn) do
    error |> RespCommon.respond(conn) |> halt()
  end

  defp check_periodic_project(conn, ""), do: conn

  defp check_periodic_project(conn, periodic_id) do
    project_id = conn.assigns.project_id

    case PeriodicSchedulerClient.get_project_id(%{"periodic_id" => periodic_id}, conn) do
      {:ok, ^project_id} -> conn
      {:ok, _other_project_id} -> conn |> resp(404, "Not Found") |> halt()
      # No schedule with that id: the scheduler creates one in the named project.
      {:error, {:user, _}} -> conn
      error -> error |> RespCommon.respond(conn) |> halt()
    end
  end

  defp definition_identifiers(yml_string) when is_binary(yml_string) do
    case parse(yml_string) do
      definition when is_map(definition) ->
        {string_at(definition, ["spec", "project"]), string_at(definition, ["metadata", "id"])}

      _ ->
        {"", ""}
    end
  end

  defp definition_identifiers(_), do: {"", ""}

  defp string_at(value, []) when is_binary(value), do: value
  defp string_at(map, [key | path]) when is_map(map), do: string_at(Map.get(map, key), path)
  defp string_at(_value, _path), do: ""

  @doc ~S"""
      iex> alias PipelinesAPI.Schedules.Common
      iex> Common.parse("version: v1.0\nmetadata: %{}")
      {:ok, %{"metadata" => "%{}", "version" => "v1.0"}}
  """
  def parse(yaml_string) do
    YamlElixir.read_from_string!(yaml_string)
  rescue
    error ->
      {:error, {:user, {error, yaml_string}}}
  catch
    a, b ->
      {:error, {:user, {{a, b}, yaml_string}}}
  end
end
