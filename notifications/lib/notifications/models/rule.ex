defmodule Notifications.Models.Rule do
  require Logger

  use Ecto.Schema
  import Ecto.Changeset
  alias Notifications.Repo
  alias Notifications.Util.ProtoStruct
  alias Semaphore.Notifications.V1alpha.Notification.Spec.Rule.Notify

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "rules" do
    belongs_to(:notification, Notifications.Models.Notification)
    has_many(:patterns, Notifications.Models.Pattern, on_delete: :delete_all)

    field(:org_id, :binary_id)

    field(:name, :string)
    field(:slack, :map)
    field(:email, :map)
    field(:webhook, :map)

    timestamps()
  end

  def new(org_id, notification_id, name, slack, email, webhook) do
    %__MODULE__{
      org_id: org_id,
      notification_id: notification_id,
      name: name,
      slack: slack,
      email: email,
      webhook: webhook
    }
  end

  def decode_slack(map), do: ProtoStruct.build!(Notify.Slack, map)
  def decode_email(map), do: ProtoStruct.build!(Notify.Email, map)
  def decode_webhook(map), do: ProtoStruct.build!(Notify.Webhook, map)

  #
  # Lookup
  #

  def find(id) do
    case Repo.get_by(__MODULE__, id: id) do
      nil -> {:error, :not_found}
      notification -> {:ok, notification}
    end
  end

  def changeset(rule, params \\ %{}) do
    rule
    |> cast(params, [:org_id, :notification_id, :name, :slack, :email, :webhook])
    |> validate_required([:org_id, :notification_id, :name, :slack, :email, :webhook])
  end
end
