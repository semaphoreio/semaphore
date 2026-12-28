defmodule Guard.Events.OrganizationRestored do
  @moduledoc """
  Event emitted when an organization is restored.
  """

  @exchange_name "organization_exchange"
  @routing_key "restored"

  @spec publish(String.t()) :: :ok
  def publish(organization_id) do
    event =
      %InternalApi.Organization.OrganizationRestored{
        org_id: organization_id,
        timestamp: %Google.Protobuf.Timestamp{
          seconds: DateTime.utc_now() |> DateTime.to_unix(:second)
        }
      }

    message = Guard.Grpc.Messages.to_binary(event)

    {:ok, channel} = AMQP.Application.get_channel(:organization)
    :ok = AMQP.Basic.publish(channel, @exchange_name, @routing_key, message)
  end
end
