defmodule Secrethub.NeighboursTest do
  @moduledoc """
  What a caller gets when a service that this one asks refuses, drops the connection, says
  nothing or is slow. No answer never counts as an answer, and isn't remembered.
  """

  use Secrethub.DataCase

  alias Secrethub.{Auth, Encryptor, ProjecthubClient}
  alias Support.{FakeServices, SecretApis}

  @org_id Ecto.UUID.generate()
  @user_id Ecto.UUID.generate()
  @project_id Ecto.UUID.generate()

  setup do
    Cachex.clear(:auth_cache)
    FakeServices.enable_features(["secrets_exposed_content"])
    FakeServices.stub_auth_user()
    FakeServices.stub_projects(@project_id)

    {:ok, channel} = Support.Grpc.connect()
    {:ok, channel: channel, org_id: @org_id, user_id: @user_id, project_id: @project_id}
  end

  for neighbour <- [:refuses, :drops, :resets] do
    describe "a service that #{neighbour}" do
      setup do
        # After a reset a call may take up to twice its own time limit
        seconds = if unquote(neighbour) == :resets, do: 65, else: 12
        {:ok, endpoint: endpoint(unquote(neighbour)), seconds: seconds}
      end

      test "with permissions gives an error that isn't remembered", ctx do
        with_setting(:rbac_grpc_endpoint, ctx.endpoint, fn ->
          assert {:error, reason} =
                   in_time(fn -> Auth.can_manage?(@org_id, @user_id) end, ctx.seconds)

          assert reason != :permission_denied
        end)

        assert Auth.can_manage?(@org_id, @user_id) == {:ok, :authorized}
      end

      test "with permissions doesn't let a request through", ctx do
        with_setting(:rbac_grpc_endpoint, ctx.endpoint, fn ->
          assert {:error, 2, "Internal Server Error"} =
                   in_time(fn -> SecretApis.create(:public, ctx, "n", ["1"]) end, ctx.seconds)
        end)

        assert Repo.aggregate(Secrethub.Secret, :count) == 0
      end

      test "with projects gives an error", ctx do
        with_setting(:projecthub_grpc_endpoint, ctx.endpoint, fn ->
          find = fn -> ProjecthubClient.find_by_name("p", @org_id, @user_id) end
          assert in_time(find, ctx.seconds) == {:error, :communication_error}
        end)

        assert {:ok, %{id: @project_id}} = ProjecthubClient.find_by_name("p", @org_id, @user_id)
      end

      test "with the encryption gives an error", ctx do
        with_sidecar(ctx.endpoint, fn ->
          assert {:error, _} = in_time(fn -> Encryptor.encrypt("text", "name") end, 12)
          assert {:error, _} = in_time(fn -> Encryptor.decrypt("text", "name") end, 12)

          # After a reset the caller's own time limit may be over first
          assert {:error, code, _message} =
                   in_time(fn -> SecretApis.create(:internal, ctx, "n", ["1"]) end, 12)

          assert code in [2, 4]
        end)

        assert Repo.aggregate(Secrethub.Secret, :count) == 0
        assert {:ok, _} = SecretApis.create(:internal, ctx, "n", ["1"])
      end
    end
  end

  describe "a service with features" do
    test "that refuses makes the lookup fail" do
      with_setting(:feature_api_endpoint, endpoint(:refuses), fn ->
        assert feature_lookup() == :raised
      end)
    end

    test "that drops the connection gives no features" do
      for neighbour <- [:drops, :resets] do
        with_setting(:feature_api_endpoint, endpoint(neighbour), fn ->
          assert feature_lookup() in [:raised, {:ok, []}]
        end)
      end
    end

    test "that answers with an error counts as one without features" do
      FunRegistry.set!(FakeServices.FeatureService, :list_organization_features, fn _, _ ->
        raise GRPC.RPCError, status: :unavailable, message: "down"
      end)

      assert feature_lookup() == {:ok, []}
    end

    test "that says nothing counts as one without features" do
      with_setting(:feature_api_endpoint, endpoint(:silent), fn ->
        assert in_time(fn -> Secrethub.FeatureHubProvider.provide_features(@org_id, []) end, 15) ==
                 {:ok, []}
      end)
    end
  end

  test "a sidecar that says nothing gives an error, not a value" do
    with_sidecar(endpoint(:silent), fn ->
      assert {:error, _} = in_time(fn -> Encryptor.decrypt("text", "name") end, 15)
    end)
  end

  test "a service has the time limit of the call for its answer" do
    FunRegistry.set!(FakeServices.RbacService, :list_user_permissions, fn _, _ ->
      Process.sleep(6_000)
      permissions = ["organization.secrets.manage"]
      %InternalApi.RBAC.ListUserPermissionsResponse{permissions: permissions}
    end)

    assert Auth.can_manage?(@org_id, @user_id) == {:ok, :authorized}
  end

  defp feature_lookup do
    Secrethub.FeatureHubProvider.provide_features(@org_id, [])
  rescue
    _ -> :raised
  end

  defp in_time(function, seconds) do
    {time, result} = :timer.tc(function)
    assert time < seconds * 1_000_000
    result
  end

  defp with_sidecar(endpoint, function) do
    with_setting(Secrethub.Encryptor, [url: endpoint], function)
  end

  defp with_setting(setting, value, function) do
    before = Application.fetch_env!(:secrethub, setting)
    Application.put_env(:secrethub, setting, value)

    try do
      function.()
    after
      Application.put_env(:secrethub, setting, before)
    end
  end

  defp endpoint(:refuses), do: "127.0.0.1:1"

  defp endpoint(behaviour) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, backlog: 100])
    {:ok, port} = :inet.port(listener)

    start_supervised!(
      Supervisor.child_spec({Task, fn -> accept(listener, behaviour) end}, id: port)
    )

    :ok = :gen_tcp.controlling_process(listener, self())

    "127.0.0.1:#{port}"
  end

  defp accept(listener, behaviour) do
    {:ok, client} = :gen_tcp.accept(listener)

    case behaviour do
      :drops -> :gen_tcp.close(client)
      :resets -> :inet.setopts(client, linger: {true, 0}) && :gen_tcp.close(client)
      :silent -> :ok
    end

    accept(listener, behaviour)
  end
end
