defmodule FrontWeb.OrganizationRegistryView do
  use FrontWeb, :view

  def limit_reached?(repositories, limit), do: limit > 0 and length(repositories) >= limit

  def usage(repositories, limit) when limit > 0,
    do: "#{length(repositories)} of #{limit} repositories"

  def usage(repositories, _limit), do: "#{length(repositories)} repositories"

  def state_label(:READY), do: "Ready"
  def state_label(:CREATING), do: "Creating"
  def state_label(:DELETING), do: "Deleting"
  def state_label(_state), do: "Unknown"

  def state_class(:READY), do: "bg-green white"
  def state_class(_state), do: "bg-yellow black-70"

  def created(repository, creators) do
    [
      created_date(repository.created_at),
      creator_name(repository.created_by, creators)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" by ")
  end

  def delete_path(conn, repository),
    do: organization_registry_path(conn, :confirm_delete, String.split(repository.name, "/"))

  def destroy_path(conn, name),
    do: organization_registry_path(conn, :delete, String.split(name, "/"))

  def example_name([repository | _]), do: repository.name
  def example_name([]), do: "app"

  defp created_date(nil), do: nil
  defp created_date(datetime), do: "Created #{Calendar.strftime(datetime, "%Y-%m-%d")}"

  defp creator_name(nil, _creators), do: nil
  defp creator_name(id, creators), do: Map.get(creators, id)
end
