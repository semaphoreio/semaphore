defmodule FrontWeb.OrganizationRegistryController do
  @moduledoc false
  use FrontWeb, :controller
  alias Front.Audit
  alias Front.Models.RegistryRepository
  require Logger

  @read_permission "organization.view"
  @read_actions ~w(show)a

  @write_permission "organization.general_settings.manage"
  @write_actions ~w(create confirm_delete delete)a

  plug(FrontWeb.Plugs.FeatureEnabled, [:secondary_hosted_agent_provider])
  plug(:require_registry)
  plug(FrontWeb.Plugs.FetchPermissions, scope: "org")
  plug(FrontWeb.Plugs.PageAccess, [permissions: @read_permission] when action in @read_actions)
  plug(FrontWeb.Plugs.PageAccess, [permissions: @write_permission] when action in @write_actions)
  plug(FrontWeb.Plugs.Header)

  plug(:put_layout, :organization_settings)

  @watchman_prefix "organization_registry.endpoint"

  def show(conn, _params) do
    Watchman.benchmark(watchman_name(:show, :duration), fn ->
      render_show(conn, name: "", name_error: nil)
    end)
  end

  def create(conn, params) do
    Watchman.benchmark(watchman_name(:create, :duration), fn ->
      name = form_value(params, "repository")

      case RegistryRepository.create(conn.assigns.organization_id, name, conn.assigns.user_id) do
        {:ok, repository} ->
          Watchman.increment(watchman_name(:create, :success))
          audit_log(conn, :Added, repository.name)

          conn
          |> put_flash(:notice, "Repository #{repository.name} created.")
          |> redirect(to: organization_registry_path(conn, :show))

        {:error, {:invalid, message}} ->
          conn
          |> put_status(422)
          |> render_show(name: name, name_error: message)

        {:error, reason} ->
          Watchman.increment(watchman_name(:create, :failure))

          conn
          |> put_status(422)
          |> render_show(name: name, name_error: nil, alert: error_message(reason))
      end
    end)
  end

  def confirm_delete(conn, %{"name" => parts}) do
    name = Enum.join(parts, "/")

    case RegistryRepository.validate_name(name) do
      :ok ->
        render_confirm_delete(conn, name, nil)

      {:error, _reason} ->
        conn
        |> put_flash(:alert, "No repository with this name.")
        |> redirect(to: organization_registry_path(conn, :show))
    end
  end

  def delete(conn, params = %{"name" => parts}) do
    Watchman.benchmark(watchman_name(:delete, :duration), fn ->
      name = Enum.join(parts, "/")
      confirmation = form_value(params, "confirmation")

      if confirmation == name do
        delete_repository(conn, name)
      else
        conn
        |> put_status(422)
        |> render_confirm_delete(name, "Type the repository name to confirm.")
      end
    end)
  end

  defp delete_repository(conn, name) do
    case RegistryRepository.delete(conn.assigns.organization_id, name, conn.assigns.user_id) do
      :ok ->
        Watchman.increment(watchman_name(:delete, :success))
        audit_log(conn, :Removed, name)

        conn
        |> put_flash(:notice, "Repository #{name} deleted.")
        |> redirect(to: organization_registry_path(conn, :show))

      {:error, reason} ->
        Watchman.increment(watchman_name(:delete, :failure))

        conn
        |> put_flash(:alert, error_message(reason))
        |> redirect(to: organization_registry_path(conn, :show))
    end
  end

  defp render_show(conn, opts) do
    {listing, unavailable} =
      case RegistryRepository.list(conn.assigns.organization_id) do
        {:ok, listing} -> {listing, nil}
        {:error, reason} -> {%{repositories: [], limit: 0}, error_message(reason)}
      end

    render(conn, "show.html",
      title: "Container registry",
      permissions: conn.assigns.permissions,
      can_manage: conn.assigns.permissions[@write_permission] == true,
      repositories: listing.repositories,
      limit: listing.limit,
      creators: creators(listing.repositories),
      unavailable: unavailable,
      name: Keyword.fetch!(opts, :name),
      name_error: Keyword.fetch!(opts, :name_error),
      name_pattern: RegistryRepository.name_pattern(),
      notice: get_flash(conn, :notice),
      alert: Keyword.get(opts, :alert) || get_flash(conn, :alert)
    )
  end

  defp render_confirm_delete(conn, name, error) do
    render(conn, "confirm_delete.html",
      title: "Delete repository #{name}",
      name: name,
      error: error,
      notice: get_flash(conn, :notice),
      alert: get_flash(conn, :alert)
    )
  end

  # Names of the users who created the repositories; the list still renders
  # without them when the lookup fails.
  defp creators(repositories) do
    ids = repositories |> Enum.map(& &1.created_by) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    if ids == [] do
      %{}
    else
      lookup_creators(ids)
    end
  end

  defp lookup_creators(ids) do
    case Front.Models.User.find_many(ids) do
      users when is_list(users) -> Map.new(users, &{&1.id, &1.name})
      _ -> %{}
    end
  rescue
    error ->
      Logger.warning("Registry page could not look up creators: #{inspect(error)}")
      %{}
  catch
    :exit, reason ->
      Logger.warning("Registry page could not look up creators: #{inspect(reason)}")
      %{}
  end

  defp form_value(params, form) do
    case params do
      %{^form => %{"name" => name}} when is_binary(name) -> String.trim(name)
      _ -> ""
    end
  end

  defp error_message(:unavailable),
    do: "The container registry is not available right now. Try again later."

  defp error_message({:rejected, message}), do: message
  defp error_message({:invalid, message}), do: message

  defp require_registry(conn, _opts) do
    if RegistryRepository.enabled?() do
      conn
    else
      conn
      |> FrontWeb.PageController.status404(%{})
      |> halt()
    end
  end

  defp audit_log(conn, operation, name) do
    conn
    |> Audit.new(:Organization, operation)
    |> Audit.add(description: audit_description(operation, name))
    |> Audit.add(resource_id: conn.assigns.organization_id)
    |> Audit.add(resource_name: name)
    |> Audit.metadata(requester_id: conn.assigns.user_id, registry_repository: name)
    |> Audit.log()
  end

  defp audit_description(:Added, name), do: "Created container registry repository #{name}"
  defp audit_description(:Removed, name), do: "Deleted container registry repository #{name}"

  defp watchman_name(action, type),
    do: [@watchman_prefix, "#{action}", "#{type}"] |> Enum.join(".")
end
