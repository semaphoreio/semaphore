defmodule Secrethub.EventsTest do
  @moduledoc "Events that are sent to the broker and that come from it, with a real broker."

  use Secrethub.DataCase

  alias InternalApi.{Audit, Feature}
  alias Support.{FakeServices, SecretApis}

  @org_id Ecto.UUID.generate()
  @user_id Ecto.UUID.generate()
  @project_id Ecto.UUID.generate()

  setup do
    Cachex.clear(:auth_cache)
    FakeServices.enable_features(["secrets_exposed_content", "project_level_secrets"])
    FakeServices.stub_auth_user()

    {:ok, connection} = AMQP.Connection.open(Application.fetch_env!(:secrethub, :amqp_url))
    {:ok, broker} = AMQP.Channel.open(connection)
    on_exit(fn -> AMQP.Connection.close(connection) end)

    {:ok, channel} = Support.Grpc.connect()
    ctx = %{channel: channel, org_id: @org_id, user_id: @user_id, project_id: @project_id}
    {:ok, Map.put(ctx, :broker, broker)}
  end

  describe "an audit event" do
    setup %{broker: broker} do
      :ok = AMQP.Exchange.declare(broker, "audit", :direct, durable: true)
      {:ok, %{queue: queue}} = AMQP.Queue.declare(broker, "", exclusive: true)
      :ok = AMQP.Queue.bind(broker, queue, "audit", routing_key: "log")
      {:ok, queue: queue}
    end

    test "is sent for each change through the public API", ctx do
      {:ok, %{metadata: %{id: id}}} = SecretApis.create(:public, ctx, "a@ b", ["1"])
      {:ok, _} = SecretApis.update(:public, ctx, id, "new", ["2"])

      added = event(ctx)

      assert %{
               resource: :Secret,
               operation: :Added,
               medium: :API,
               user_id: @user_id,
               org_id: @org_id,
               resource_id: ^id,
               resource_name: "a@ b",
               description: "Added secret a@ b",
               metadata: "{}",
               ip_address: "",
               username: "",
               operation_id: ""
             } = added

      assert (System.os_time(:second) - added.timestamp.seconds) in 0..10

      assert %{operation: :Modified, resource_name: "a@ b", description: "Updated secret a@ b"} =
               event(ctx)
    end

    test "has the address and the program of the client", ctx do
      headers = %{
        "x-semaphore-user-id" => @user_id,
        "x-semaphore-org-id" => @org_id,
        "x-request-id" => "r",
        "x-forwarded-for" => "10.0.0.1, 10.0.0.2"
      }

      {:ok, %{metadata: %{id: id}}} = SecretApis.create(:public_project, ctx, "ž", ["1"])
      assert %{operation: :Added, resource_id: ^id, resource_name: "ž"} = event(ctx)

      alias Semaphore.ProjectSecrets.V1.{DeleteSecretRequest, ProjectSecretsApi}
      request = %DeleteSecretRequest{secret_id_or_name: "ž", project_id_or_name: @project_id}

      assert {:ok, _} =
               ProjectSecretsApi.Stub.delete_secret(ctx.channel, request, metadata: headers)

      description = "Deleted secret ž in the project: #{@project_id}"

      assert %{
               operation: :Removed,
               operation_id: "r",
               ip_address: "10.0.0.1",
               resource_id: "",
               description: ^description
             } = event(ctx)
    end

    test "that can't be sent makes the request fail after the change is saved", ctx do
      url = Application.fetch_env!(:secrethub, :amqp_url)
      on_exit(fn -> Application.put_env(:secrethub, :amqp_url, url) end)
      Application.put_env(:secrethub, :amqp_url, "amqp://127.0.0.1:1")

      assert SecretApis.create(:public, ctx, "n", ["1"]) == {:error, 2, "Internal Server Error"}
      assert {:ok, _} = SecretApis.read(:public, ctx, "n")
    end
  end

  test "a change of features is read again", ctx do
    enabled? = fn -> FeatureProvider.feature_enabled?(:new_one, param: @org_id) end
    refute enabled?.()

    ok = FakeServices.FeatureService
    FunRegistry.set!(ok, :list_organization_features, fn _, _ -> features(["new_one"]) end)
    refute enabled?.()

    event = %Feature.OrganizationFeaturesChanged{org_id: @org_id}
    event = Feature.OrganizationFeaturesChanged.encode(event)

    :ok =
      AMQP.Basic.publish(ctx.broker, "feature_exchange", "organization_features_changed", event)

    wait_until(enabled?)
  end

  test "an event that can't be handled waits for the next try", %{broker: broker} do
    delay_queue = "secrethub.secret_destroyer.deleted.delay.10"
    before = messages(broker, delay_queue)
    :ok = AMQP.Basic.publish(broker, "project_exchange", "deleted", <<10, 200>>)

    wait_until(fn -> messages(broker, delay_queue) == before + 1 end)

    assert {:ok, <<10, 200>>, %{headers: headers}} =
             AMQP.Basic.get(broker, delay_queue, no_ack: true)

    assert {"retry_count", :long, 1} in headers
  end

  defp features(names) do
    %Feature.ListOrganizationFeaturesResponse{
      organization_features:
        for name <- names do
          %Feature.OrganizationFeature{
            feature: %Feature.Feature{type: name},
            availability: %Feature.Availability{state: :ENABLED, quantity: 1}
          }
        end
    }
  end

  defp event(%{broker: broker, queue: queue}) do
    wait_until(fn -> messages(broker, queue) > 0 end)
    {:ok, event, _} = AMQP.Basic.get(broker, queue, no_ack: true)
    Audit.Event.decode(event)
  end

  defp messages(broker, queue) do
    {:ok, %{message_count: count}} = AMQP.Queue.declare(broker, queue, passive: true)
    count
  end

  defp wait_until(condition, tries \\ 100) do
    cond do
      condition.() -> :ok
      tries == 0 -> flunk("Nothing happened in 5 seconds")
      true -> Process.sleep(50) && wait_until(condition, tries - 1)
    end
  end
end
