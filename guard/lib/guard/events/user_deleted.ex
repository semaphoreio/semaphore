defmodule Guard.Events.UserDeleted do
  @spec publish(String.t(), String.t(), String.t()) :: :ok
  def publish(user_id, exchange_name, routing_key) do
    event =
      %InternalApi.User.UserDeleted{
        user_id: user_id,
        timestamp: %Google.Protobuf.Timestamp{
          seconds: DateTime.utc_now() |> DateTime.to_unix(:second)
        }
      }

    message = Guard.Grpc.Messages.to_binary(event)

    {:ok, channel} = AMQP.Application.get_channel(:user)

    Tackle.Exchange.create(channel, exchange_name)
    :ok = Tackle.Exchange.publish(channel, exchange_name, message, routing_key)
  end
end
