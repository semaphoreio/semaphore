defmodule Projecthub.FeatureProviderInvalidatorWorkerTest do
  use Projecthub.DataCase

  alias InternalApi.Feature.{ListOrganizationFeaturesRequest, OrganizationFeaturesChanged}
  alias Support.RawService

  @exchange "feature_exchange"
  # Shared by all instances. A queue with another name would leave these behind, with messages in them.
  @queues ["projecthub.feature_exchange.features_changed", "projecthub.feature_exchange.organization_features_changed"]

  setup do
    RawService.use_address(:feature_grpc_endpoint, RawService.start(fn _name, _request -> {:ok, ""} end))
    {:ok, connection} = AMQP.Connection.open(url())
    on_exit(fn -> AMQP.Connection.close(connection) end)
    {:ok, channel} = AMQP.Channel.open(connection)

    %{channel: channel}
  end

  test "listens on the queues that all instances share", %{channel: channel} do
    for queue <- @queues do
      assert {:ok, %{queue: ^queue, consumer_count: 1}} = eventually(fn -> consumed(channel, queue) end)
      assert {:ok, _status} = AMQP.Queue.status(channel, queue <> ".delay.10")
      assert {:ok, _status} = AMQP.Queue.status(channel, queue <> ".dead")
    end
  end

  test "gets the features again after a change" do
    publish("features_changed", "")
    assert_receive {:request, "ListFeatures", "", _headers}, 5_000
  end

  test "gets the features of an organization again after a change" do
    publish(
      "organization_features_changed",
      OrganizationFeaturesChanged.encode(%OrganizationFeaturesChanged{org_id: "o"})
    )

    assert_receive {:request, "ListOrganizationFeatures", request, _headers}, 5_000
    assert ListOrganizationFeaturesRequest.decode(request) == %ListOrganizationFeaturesRequest{org_id: "o"}
  end

  test "leaves no message behind", %{channel: channel} do
    publish("features_changed", "")
    assert_receive {:request, "ListFeatures", "", _headers}, 5_000

    for queue <- @queues, name <- [queue, queue <> ".delay.10", queue <> ".dead"] do
      assert {:ok, %{message_count: 0}} = AMQP.Queue.status(channel, name)
    end
  end

  defp consumed(channel, queue) do
    case AMQP.Queue.status(channel, queue) do
      {:ok, %{consumer_count: 0}} -> nil
      status -> status
    end
  end

  defp eventually(check, attempts \\ 50) do
    cond do
      result = check.() ->
        result

      attempts > 0 ->
        Process.sleep(100)
        eventually(check, attempts - 1)

      true ->
        nil
    end
  end

  defp publish(routing_key, message),
    do: Tackle.publish(message, url: url(), exchange: @exchange, routing_key: routing_key)

  defp url, do: Application.fetch_env!(:projecthub, :amqp_url)
end
