defmodule Secrethub.ApiEdgeCasesTest do
  @moduledoc """
  Requests from clients of other versions, large ones and ones that are refused: the answers and
  their texts, as every client shows them.
  """

  use Secrethub.DataCase
  import ExUnit.CaptureLog

  alias InternalApi.Secrethub, as: API
  alias InternalApi.Secrethub.SecretService
  alias Semaphore.ProjectSecrets.V1, as: PublicProject
  alias Semaphore.ProjectSecrets.V1.ProjectSecretsApi
  alias Semaphore.Secrets.V1beta, as: Public
  alias Semaphore.Secrets.V1beta.SecretsApi
  alias Support.{FakeServices, RawCodec, SecretApis}

  @org_id Ecto.UUID.generate()
  @user_id Ecto.UUID.generate()
  @project_id Ecto.UUID.generate()
  @special <<0>> <> "\r\n\t\u2028\"\\/"
  @internal_error {:error, %GRPC.RPCError{status: 2, message: "Internal Server Error"}}

  setup do
    Cachex.clear(:auth_cache)
    FakeServices.enable_features(["secrets_exposed_content", "project_level_secrets"])
    FakeServices.stub_auth_user()

    {:ok, channel} = Support.Grpc.connect()
    {:ok, channel: channel, org_id: @org_id, user_id: @user_id, project_id: @project_id}
  end

  describe "a request with a field that is newer than this version" do
    setup ctx do
      {:ok, raw} = Support.Grpc.connect("localhost:50051", codec: RawCodec)
      {:ok, _} = Support.Factories.Secret.create("org", @org_id)
      {:ok, _} = SecretApis.create(:public_project, ctx, "project", ["1"])
      {:ok, raw: raw, meta: SecretApis.meta(ctx), headers: SecretApis.headers(ctx)}
    end

    test "is answered by the internal API", %{raw: raw, meta: meta} do
      checkout = %API.CheckoutMetadata{job_id: "job"}

      requests = [
        list: %API.ListRequest{metadata: meta},
        list_keyset: %API.ListKeysetRequest{metadata: meta},
        list_keyset: %API.ListKeysetRequest{
          metadata: meta,
          secret_level: :PROJECT,
          page_size: 1,
          project_id: @project_id
        },
        list_keyset: %API.ListKeysetRequest{
          metadata: meta,
          secret_level: :DEPLOYMENT_TARGET,
          page_size: 1,
          deployment_target_id: @project_id
        },
        describe: %API.DescribeRequest{metadata: meta, name: "org"},
        describe_many: %API.DescribeManyRequest{metadata: meta, names: ["org", "project"]},
        checkout_many: %API.CheckoutManyRequest{
          metadata: meta,
          checkout_metadata: checkout,
          names: ["org", "project"],
          project_id: @project_id
        },
        destroy: %API.DestroyRequest{metadata: meta, name: "org"}
      ]

      for {rpc, request} <- requests do
        assert {:ok, response} = apply(SecretService.Stub, rpc, [raw, request])
        assert response.metadata.status.code == :OK
      end

      keys = [keys_path: "priv/secret_keys_in_tests"]
      Application.put_env(:secrethub, Secrethub.KeyVault, keys)
      on_exit(fn -> Application.put_env(:secrethub, Secrethub.KeyVault, nil) end)
      assert {:ok, %{key: _}} = SecretService.Stub.get_key(raw, %API.GetKeyRequest{})

      assert {:ok, %{claims: [_ | _]}} =
               SecretService.Stub.get_jwt_config(raw, %API.GetJWTConfigRequest{org_id: @org_id})

      claim = %API.ClaimConfig{name: "sub", is_active: true}
      request = %API.UpdateJWTConfigRequest{org_id: @org_id, claims: [claim]}
      assert {:ok, %{org_id: @org_id}} = SecretService.Stub.update_jwt_config(raw, request)

      request = %API.GenerateOpenIDConnectTokenRequest{org_id: @org_id, expires_in: 60}
      assert {:ok, %{token: _}} = SecretService.Stub.generate_open_id_connect_token(raw, request)
    end

    test "is answered by the public APIs", %{raw: raw, headers: headers} do
      requests = [
        {SecretsApi.Stub, :list_secrets, %Public.ListSecretsRequest{}},
        {SecretsApi.Stub, :get_secret, %Public.GetSecretRequest{secret_id_or_name: "org"}},
        {SecretsApi.Stub, :delete_secret, %Public.DeleteSecretRequest{secret_id_or_name: "org"}},
        {ProjectSecretsApi.Stub, :list_secrets,
         %PublicProject.ListSecretsRequest{project_id_or_name: @project_id}},
        {ProjectSecretsApi.Stub, :get_secret,
         %PublicProject.GetSecretRequest{
           project_id_or_name: @project_id,
           secret_id_or_name: "project"
         }},
        {ProjectSecretsApi.Stub, :delete_secret,
         %PublicProject.DeleteSecretRequest{
           project_id_or_name: @project_id,
           secret_id_or_name: "project"
         }}
      ]

      for {stub, rpc, request} <- requests do
        assert {:ok, _} = apply(stub, rpc, [raw, request, headers])
      end
    end

    test "saves a secret when every message in it has one", ctx do
      env_var = %API.Secret.EnvVar{name: "V", value: "1"}
      file = %API.Secret.File{path: "/f", content: "2"}
      config = %API.Secret.OrgConfig{projects_access: :ALLOWED, project_ids: ["p"]}

      data =
        RawCodec.field(1, RawCodec.encode(env_var)) <>
          RawCodec.field(2, RawCodec.encode(file)) <> RawCodec.unknown_field()

      secret = fn metadata, more ->
        RawCodec.field(1, RawCodec.encode(metadata)) <>
          RawCodec.field(2, data) <> more <> RawCodec.unknown_field()
      end

      meta = RawCodec.field(1, RawCodec.encode(ctx.meta))
      org_config = RawCodec.field(3, RawCodec.encode(config))

      project_config =
        RawCodec.field(4, RawCodec.encode(%API.Secret.ProjectConfig{project_id: @project_id}))

      org_metadata = %API.Secret.Metadata{name: "new"}

      project_metadata = %API.Secret.Metadata{
        name: "new",
        org_id: @org_id,
        level: :PROJECT,
        created_by: @user_id,
        updated_by: @user_id
      }

      for {metadata, more} <- [{org_metadata, org_config}, {project_metadata, project_config}],
          rpc <- [:create, :update] do
        metadata = %{metadata | id: Process.get(metadata.level, "")}
        request = meta <> RawCodec.field(2, secret.(metadata, more))

        assert {:ok, %{metadata: %{status: %{code: :OK}}, secret: saved}} =
                 apply(SecretService.Stub, rpc, [ctx.raw, request])

        assert [%{name: "V", value: "1"}] = saved.data.env_vars
        assert [%{path: "/f", content: "2"}] = saved.data.files
        Process.put(metadata.level, saved.metadata.id)
      end

      public = RawCodec.encode(%Public.Secret.Metadata{name: "public"})
      public = RawCodec.field(1, public) <> RawCodec.field(2, data) <> RawCodec.unknown_field()

      assert {:ok, %{data: %{env_vars: [_], files: [_]}}} =
               SecretsApi.Stub.create_secret(ctx.raw, public, ctx.headers)

      update = RawCodec.field(1, "public") <> RawCodec.field(2, public)

      assert {:ok, %{data: %{env_vars: [_], files: [_]}}} =
               SecretsApi.Stub.update_secret(ctx.raw, update, ctx.headers)

      metadata = %PublicProject.Secret.Metadata{name: "public", project_id_or_name: @project_id}
      public = RawCodec.field(1, RawCodec.encode(metadata)) <> RawCodec.field(2, data)
      public = public <> RawCodec.unknown_field()

      assert {:ok, %{data: %{env_vars: [_], files: [_]}}} =
               ProjectSecretsApi.Stub.create_secret(ctx.raw, public, ctx.headers)

      update =
        RawCodec.field(1, "public") <>
          RawCodec.field(2, @project_id) <> RawCodec.field(3, public)

      assert {:ok, %{data: %{env_vars: [_], files: [_]}}} =
               ProjectSecretsApi.Stub.update_secret(ctx.raw, update, ctx.headers)
    end
  end

  describe "a large secret" do
    @mb 1024 * 1024

    for api <- SecretApis.all() do
      test "is saved up to 6 MB, #{api} API", ctx do
        # One value is stored twice, as a variable and as a file
        for size <- [3.9, 4.5, 5.9] do
          value = String.duplicate("x", round(size * @mb / 2))
          name = "n#{size}"

          assert {:ok, secret} = SecretApis.create(unquote(api), ctx, name, [value])
          assert [%{value: ^value}] = secret.data.env_vars
          assert {:ok, secret} = SecretApis.read(unquote(api), ctx, name)
          assert [%{content: ^value}] = secret.data.files
        end

        value = String.duplicate("x", round(6.1 * @mb / 2))
        assert {:error, _, message} = SecretApis.create(unquote(api), ctx, "big", [value])
        assert message =~ "size content is too big"
      end
    end
  end

  test "values are bytes, and nothing about them is changed or checked", ctx do
    for bytes <- [<<0xE9>>, <<"caf", 0xE9>>, <<"a", 0xFF, "b">>, <<0xC3>>, <<0xED, 0xA0, 0x80>>],
        api <- SecretApis.all() do
      name = "#{api}-#{Base.encode16(bytes)}"
      assert {:ok, _} = SecretApis.create(api, ctx, name, [bytes, @special])

      assert {:ok, %{data: %{env_vars: variables, files: files}}} =
               SecretApis.read(api, ctx, name)

      assert Enum.map(variables, & &1.value) == [bytes, @special]
      assert Enum.map(files, & &1.content) == [bytes, @special]
    end

    save = fn variable, path ->
      secret = %API.Secret{
        metadata: %API.Secret.Metadata{name: "names", org_id: @org_id},
        data: %API.Secret.Data{
          env_vars: [%API.Secret.EnvVar{name: variable, value: "1"}],
          files: [%API.Secret.File{path: path, content: "1"}]
        }
      }

      request = %API.CreateRequest{metadata: SecretApis.meta(ctx), secret: secret}
      {:ok, response} = SecretService.Stub.create(ctx.channel, request)
      response
    end

    assert %{metadata: %{status: status}} = save.(<<"A", 0xE9>>, "/")

    assert {status.code, status.message} ==
             {:FAILED_PRECONDITION, "env_vars name of enviorment variable is invalid"}

    assert %{metadata: %{status: %{code: :OK}}} = save.("A", <<"/", 0xE9>>)
    assert {:ok, %{data: %{files: files}}} = SecretApis.read(:internal, ctx, "names")
    assert [%{path: <<"/", 0xE9>>}] = files
  end

  test "bytes that can't be stored are refused with a text that doesn't have them", ctx do
    text = "env_vars value is invalid, files content is invalid"

    for {api, code} <- [internal: :FAILED_PRECONDITION, public: 3] do
      assert SecretApis.create(api, ctx, "n", [<<0, 1, 0x80, 0xFE, 10>>]) == {:error, code, text}
    end
  end

  describe "a refused request" do
    test "of the internal API has its text in the answer", ctx do
      meta = SecretApis.meta(ctx)
      {:ok, secret} = SecretApis.create(:internal, ctx, "taken", ["1"])

      assert SecretApis.create(:internal, ctx, "taken", ["1"]) ==
               {:error, :FAILED_PRECONDITION, "name has already been taken"}

      assert SecretApis.create(:internal, ctx, "50% off ž", ["1"]) ==
               {:error, :FAILED_PRECONDITION,
                "name can only include alpha-numeric characters, dashes, underscores and dots"}

      assert SecretApis.create(:internal, ctx, @project_id, ["1"]) ==
               {:error, :FAILED_PRECONDITION, "name should not be in uuid format"}

      assert SecretApis.update(:internal, ctx, @project_id, "50% off ž", ["1"]) ==
               {:error, :NOT_FOUND, "Secret 50% off ž not found"}

      assert SecretApis.update(:internal, ctx, secret.metadata.id, "", ["1"]) ==
               {:error, 2, "Unknown error"}

      assert SecretApis.read(:internal, ctx, "nothing") == {:error, :NOT_FOUND, ""}

      request = %API.CheckoutManyRequest{metadata: meta, names: ["taken"]}

      assert {:ok, %{metadata: %{status: status}, secrets: []}} =
               SecretService.Stub.checkout_many(ctx.channel, request)

      assert {status.code, status.message} ==
               {:FAILED_PRECONDITION, "checkout_metadata is required"}
    end

    test "of the public APIs has its text in the error", ctx do
      {:ok, _} = SecretApis.create(:public, ctx, "taken", ["1"])

      assert SecretApis.create(:public, ctx, "taken", ["1"]) ==
               {:error, 3, "name has already been taken"}

      for name <- ["50% off ž", "a%20b", "%", "日本 🚀"] do
        assert SecretApis.read(:public, ctx, name) == {:error, 5, "Secret #{name} not found"}
      end

      assert SecretApis.read(:public_project, ctx, "50% off ž") == {:error, 5, "secret not found"}

      FakeServices.stub_auth_user([])
      ctx = %{ctx | org_id: Ecto.UUID.generate()}

      assert SecretApis.create(:public, ctx, "n", ["1"]) ==
               {:error, 7, "You are not authorized to create secrets"}

      assert SecretApis.create(:public_project, ctx, "n", ["1"]) ==
               {:error, 7, "User is not authorized to perform this operation"}
    end

    test "that this version can't handle is an internal error", ctx do
      meta = SecretApis.meta(ctx)
      checkout = %API.CheckoutMetadata{job_id: "job"}

      for {rpc, request} <- [
            describe: %API.DescribeRequest{metadata: meta},
            describe: %API.DescribeRequest{metadata: meta, name: "n", secret_level: 7},
            describe: %API.DescribeRequest{name: "n"},
            list_keyset: %API.ListKeysetRequest{metadata: meta, order: 7},
            checkout: %API.CheckoutRequest{
              metadata: meta,
              checkout_metadata: checkout,
              name: "n"
            },
            checkout: %API.CheckoutRequest{metadata: meta, name: "n"}
          ] do
        assert apply(SecretService.Stub, rpc, [ctx.channel, request]) == @internal_error
      end
    end

    test "is logged as an error only if the service failed", ctx do
      count = fn request ->
        log = capture_log(fn -> assert {:error, _, _} = request.() end)
        length(String.split(log, "[error]")) - 1
      end

      assert count.(fn -> SecretApis.read(:public, ctx, "nothing") end) == 0
      assert count.(fn -> SecretApis.read(:public_project, ctx, "nothing") end) == 0
      assert count.(fn -> SecretApis.create(:public, ctx, "", ["1"]) end) == 1
    end
  end

  test "a page token from an older release still works", ctx do
    for name <- ["a", "b @2", "c"], do: {:ok, _} = SecretApis.create(:public, ctx, name, ["1"])

    list = fn page_token ->
      request = %Public.ListSecretsRequest{page_size: 2, page_token: page_token}
      {:ok, page} = SecretsApi.Stub.list_secrets(ctx.channel, request, SecretApis.headers(ctx))
      {Enum.map(page.secrets, & &1.metadata.name), page.next_page_token}
    end

    assert {["a", "b @2"], token} = list.("")
    {:ok, %{metadata: %{id: id}}} = SecretApis.read(:public, ctx, "b @2")
    cursor = %{id: id, name: "b @2"}
    assert token |> Base.url_decode64!() |> :erlang.binary_to_term() == cursor

    # An Erlang map with the names `id` and `name`, as Erlang 25 and older write them
    text = fn text -> <<109, byte_size(text)::32, text::binary>> end
    names = [<<100, 0, 2, "id">>, text.(id), <<100, 0, 4, "name">>, text.("b @2")]
    token = Base.url_encode64(IO.iodata_to_binary([<<131, 116, 0, 0, 0, 2>> | names]))

    assert list.(token) == {["c"], ""}
  end
end
