defmodule Dashboardhub.Messages do
  @moduledoc """
  Requests and answers of both APIs, as bytes. The field numbers are the contract with callers.
  """

  import Dashboardhub.Wire

  @org "12345678-1234-5678-0000-010101010101"
  @user "12345678-1234-5678-0000-010101010102"

  @public "/semaphore.dashboards.v1alpha.DashboardsApi/"
  @internal "/InternalApi.Dashboardhub.DashboardsService/"

  def org, do: @org
  def user, do: @user

  @doc "The five calls that both APIs have. An answer is reduced to what it holds."
  def request(:public, method, args) do
    {name, message} =
      case {method, args} do
        {:list, [size, token]} -> {"ListDashboards", int_field(1, size) <> string(2, token)}
        {:get, [id_or_name]} -> {"GetDashboard", string(1, id_or_name)}
        {:create, [dashboard]} -> {"CreateDashboard", dashboard}
        {:update, [id, dashboard]} -> {"UpdateDashboard", string(1, id) <> bytes(2, dashboard)}
        {:delete, [id_or_name]} -> {"DeleteDashboard", string(1, id_or_name)}
      end

    headers = [{"x-semaphore-org-id", @org}, {"x-semaphore-user-id", @user}]
    call(@public <> name, message, headers)
  end

  def request(:internal, method, args) do
    {name, message} =
      case {method, args} do
        {:list, [size, token]} -> {"List", int_field(2, size) <> string(3, token)}
        {:get, [id_or_name]} -> {"Describe", string(2, id_or_name)}
        {:create, [dashboard]} -> {"Create", bytes(2, dashboard)}
        {:update, [id, dashboard]} -> {"Update", string(2, id) <> bytes(3, dashboard)}
        {:delete, [id_or_name]} -> {"Destroy", string(2, id_or_name)}
      end

    answer = call(@internal <> name, meta() <> message)

    # The internal API wraps a single dashboard in a message of its own.
    case {method, answer} do
      {method, %{body: body}} when method in [:get, :create, :update] and is_binary(body) ->
        [{1, dashboard}] = fields(body)
        %{answer | body: dashboard}

      _ ->
        answer
    end
  end

  def meta(org \\ @org, user \\ @user), do: bytes(1, string(4, org) <> string(5, user))

  @doc "A dashboard as a caller sends it: name, title and widgets."
  def dashboard(name, title, widgets) do
    bytes(1, string(1, name) <> string(3, title)) <> bytes(2, widgets(widgets))
  end

  @doc "A dashboard as the service answers it. Only the internal API has the organization."
  def answer(api, id, name, title, widgets, created, updated) do
    org = if api == :internal, do: string(6, @org), else: ""

    metadata =
      string(1, name) <>
        string(2, id) <> string(3, title) <> int(4, created) <> int(5, updated) <> org

    bytes(1, metadata) <> bytes(2, widgets(widgets))
  end

  def widgets(widgets) do
    Enum.map_join(widgets, fn {name, type, filters} ->
      entries = Enum.map_join(filters, fn {k, v} -> bytes(3, entry(k, v)) end)
      bytes(2, string(1, name) <> string(2, type) <> entries)
    end)
  end

  # A map entry leaves out an empty key or value, like any other message.
  defp entry(key, value), do: string(1, key) <> string(2, value)

  defp int_field(_field, 0), do: ""
  defp int_field(field, value), do: int(field, value)
end
