defmodule Audit.ConsumerTest do
  use Support.DataCase

  import ExUnit.CaptureLog

  alias InternalApi, as: IA
  alias InternalApi.Audit.Event.{Resource, Operation, Medium}

  test "consuming events" do
    stub_user()
    stub_feature()

    org_id = Ecto.UUID.generate()

    Audit.Consumer.handle_message(secret_event(org_id))

    events = Audit.Event.all(%{org_id: org_id})

    assert length(events) == 1
    assert Enum.at(events, 0).medium == Medium.value(:API)
  end

  test "consuming events with MCP medium" do
    stub_user()
    stub_feature()

    org_id = Ecto.UUID.generate()

    event =
      IA.Audit.Event.new(
        resource: Resource.value(:Secret),
        operation: Operation.value(:Added),
        org_id: org_id,
        user_id: Ecto.UUID.generate(),
        ip_address: "2.3.4.5",
        operation_id: Ecto.UUID.generate(),
        timestamp: Google.Protobuf.Timestamp.new(seconds: 1_522_754_259),
        resource_id: Ecto.UUID.generate(),
        resource_name: "my-secret",
        metadata: Poison.encode!(%{"hello" => "world"}),
        medium: Medium.value(:MCP)
      )
      |> IA.Audit.Event.encode()

    Audit.Consumer.handle_message(event)

    events = Audit.Event.all(%{org_id: org_id})

    assert length(events) == 1
    assert Enum.at(events, 0).medium == Medium.value(:MCP)
  end

  test "stores an event right after audit_logs is turned on for an organization" do
    stub_user()
    stub_feature(:HIDDEN)

    org_id = Ecto.UUID.generate()

    Audit.Consumer.handle_message(secret_event(org_id))
    assert Audit.Event.all(%{org_id: org_id}) == []

    stub_feature(:ENABLED)

    Audit.Consumer.handle_message(secret_event(org_id))
    assert Audit.Event.all(%{org_id: org_id}) == []

    organization_features_changed(org_id)

    Audit.Consumer.handle_message(secret_event(org_id))
    assert length(Audit.Event.all(%{org_id: org_id})) == 1
  end

  test "a failed reload returns :ok and the change applies once the feature service answers" do
    stub_user()
    stub_feature(:HIDDEN)

    org_id = Ecto.UUID.generate()

    Audit.Consumer.handle_message(secret_event(org_id))
    assert Audit.Event.all(%{org_id: org_id}) == []

    stub_feature(:ENABLED)
    endpoint = close_feature_endpoint()

    assert organization_features_changed(org_id) == :ok
    assert Audit.FeatureProviderInvalidatorWorker.features_changed("") == :ok

    Application.put_env(:audit, :feature_api_endpoint, endpoint)

    Audit.Consumer.handle_message(secret_event(org_id))
    assert length(Audit.Event.all(%{org_id: org_id})) == 1
  end

  test "keeps storing events of an organization with audit_logs after a reload hits an RPC error" do
    stub_user()
    stub_feature(:ENABLED)

    org_id = Ecto.UUID.generate()

    Audit.Consumer.handle_message(secret_event(org_id))
    assert length(Audit.Event.all(%{org_id: org_id})) == 1

    GrpcMock.stub(FeatureMock, :list_organization_features, fn _, _ ->
      raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "unavailable"
    end)

    assert organization_features_changed(org_id) == :ok

    stub_feature(:ENABLED)

    Audit.Consumer.handle_message(secret_event(org_id))
    assert length(Audit.Event.all(%{org_id: org_id})) == 2
  end

  test "logs an event it skips for an organization without audit_logs" do
    stub_user()
    stub_feature(:HIDDEN)

    org_id = Ecto.UUID.generate()

    log = capture_log(fn -> Audit.Consumer.handle_message(secret_event(org_id)) end)

    assert Audit.Event.all(%{org_id: org_id}) == []
    assert log =~ "Skipping Secret.Added event for org #{org_id}: audit_logs is not enabled"
  end

  test "logs an event it skips because the feature lookup failed" do
    stub_user()
    close_feature_endpoint()

    org_id = Ecto.UUID.generate()

    log = capture_log(fn -> Audit.Consumer.handle_message(secret_event(org_id)) end)

    assert Audit.Event.all(%{org_id: org_id}) == []
    assert log =~ "Skipping Secret.Added event for org #{org_id}: feature lookup failed"
    refute log =~ "is not enabled"
  end

  defp organization_features_changed(org_id) do
    IA.Feature.OrganizationFeaturesChanged.new(org_id: org_id)
    |> IA.Feature.OrganizationFeaturesChanged.encode()
    |> Audit.FeatureProviderInvalidatorWorker.organization_features_changed()
  end

  defp close_feature_endpoint do
    {:ok, socket} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)

    endpoint = Application.fetch_env!(:audit, :feature_api_endpoint)
    Application.put_env(:audit, :feature_api_endpoint, "127.0.0.1:#{port}")
    on_exit(fn -> Application.put_env(:audit, :feature_api_endpoint, endpoint) end)

    endpoint
  end

  defp secret_event(org_id) do
    IA.Audit.Event.new(
      resource: Resource.value(:Secret),
      operation: Operation.value(:Added),
      org_id: org_id,
      user_id: Ecto.UUID.generate(),
      ip_address: "2.3.4.5",
      operation_id: Ecto.UUID.generate(),
      timestamp: Google.Protobuf.Timestamp.new(seconds: 1_522_754_259),
      resource_id: Ecto.UUID.generate(),
      resource_name: "my-secret",
      metadata: Poison.encode!(%{"hello" => "world"}),
      medium: Medium.value(:API)
    )
    |> IA.Audit.Event.encode()
  end
end
