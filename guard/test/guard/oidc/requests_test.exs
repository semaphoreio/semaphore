defmodule Guard.OIDC.RequestsTest do
  @moduledoc """
  The requests to the identity provider as they leave this service, with the HTTP client that is
  used in production, and which tokens are accepted.
  """

  use Guard.RepoCase, async: false

  import ExUnit.CaptureLog

  alias Guard.Api.OIDC, as: Api
  alias Guard.Mocks.OpenIDConnect, as: Provider
  alias Guard.OIDC

  @client %{client_id: "client"}
  @user %{id: "7a1c3cd8-0d4c-4d0c-8a4c-3f4d3a1b2c5e", name: "Zoë van Dyk", email: "zoë@b.co"}

  setup do
    oidc = Application.get_env(:guard, :oidc)
    adapter = Application.get_env(:tesla, :adapter)

    on_exit(fn ->
      Application.put_env(:guard, :oidc, oidc)
      Application.put_env(:tesla, :adapter, adapter)
    end)

    provider = Provider.discovery_document_server()
    url = "http://localhost:#{provider.port}"

    Application.put_env(:tesla, :adapter, Tesla.Adapter.Hackney)

    Application.put_env(:guard, :oidc,
      discovery_url: url <> "/.well-known/openid-configuration",
      client_id: "client",
      client_secret: "a&b=ž",
      manage_url: url <> "/manage",
      manage_client_id: "manage",
      manage_client_secret: "s"
    )

    {:ok, provider: provider, url: url}
  end

  describe "tokens" do
    test "are asked for with a form", %{provider: provider, url: url} do
      {token, _claims} = Provider.generate_openid_connect_token(@client, @user)
      expect_token(provider, %{"id_token" => token, "access_token" => "a"})

      assert OIDC.get_api_token() == {:ok, "a"}

      assert_receive {:token, ["application/x-www-form-urlencoded"], body}

      assert params(body) == [
               {"client_id", "manage"},
               {"client_secret", "s"},
               {"grant_type", "client_credentials"}
             ]

      {:ok, {user, tokens}} = OIDC.exchange_code("c+/=", "v", url <> "/back?x=1")
      assert user == %{oidc_user_id: @user.id, email: "zoë@b.co", name: "Zoë van Dyk"}
      assert %{id_token: ^token, access_token: "a", refresh_token: ""} = tokens
      assert_in_delta DateTime.to_unix(tokens.expires_at), System.os_time(:second) + 300, 5

      assert_receive {:token, _type, body}

      assert body =~ "client_secret=a%26b%3D%C5%BE"
      assert body =~ "code=c%2B%2F%3D"

      assert params(body) == [
               {"client_id", "client"},
               {"client_secret", "a&b=ž"},
               {"code", "c+/="},
               {"code_verifier", "v"},
               {"grant_type", "authorization_code"},
               {"redirect_uri", url <> "/back?x=1"}
             ]

      assert {:ok, _} = OIDC.refresh_token("r")
      assert_receive {:token, _type, body}

      assert params(body) == [
               {"client_id", "client"},
               {"client_secret", "a&b=ž"},
               {"grant_type", "refresh_token"},
               {"refresh_token", "r"}
             ]
    end

    test "are accepted only with the right signature, audience and time", %{provider: provider} do
      exchange = fn token ->
        expect_token(provider, %{"id_token" => token, "access_token" => "a"})
        OIDC.exchange_code("c", "v", "http://localhost/back")
      end

      signed = fn claims ->
        {token, _claims} = Provider.generate_openid_connect_token(@client, @user, claims)
        token
      end

      now = System.os_time(:second)
      good = signed.(%{})
      [header, claims, signature] = String.split(good, ".")
      public = Provider.jwks() |> Map.take(["kty", "n", "e"]) |> JOSE.JWK.from()
      {_, pem} = JOSE.JWK.to_pem(public)
      none = Base.url_encode64(~s({"alg":"none"}), padding: false)
      other = Base.url_encode64(~s({"aud":"client","exp":4070908800}), padding: false)

      hmac =
        JOSE.JWK.from_oct(pem)
        |> JOSE.JWS.sign(~s({"aud":"client","exp":4070908800}), %{"alg" => "HS256"})
        |> JOSE.JWS.compact()
        |> elem(1)

      for {name, token} <- [
            {"signed", good},
            {"a list of audiences", signed.(%{"aud" => ["other", "client"]})},
            {"expired a moment ago", signed.(%{"exp" => now - 5})}
          ] do
        assert {^name, {:ok, {_user, _tokens}}} = {name, exchange.(token)}
      end

      failed = {:error, {:invalid_jwt, "verification failed"}}

      for {name, token, answer} <- [
            {"without an algorithm", Enum.join([none, claims, ""], "."), failed},
            {"with the public key as a secret", hmac, failed},
            {"other claims", Enum.join([header, other, signature], "."), failed},
            {"no signature", Enum.join([header, claims, ""], "."), failed},
            {"expired", signed.(%{"exp" => now - 60}),
             {:error, {:invalid_jwt, "invalid exp claim: token has expired"}}},
            {"time as a text", signed.(%{"exp" => "4070908800"}),
             {:error, {:invalid_jwt, "invalid exp claim: is invalid"}}},
            {"other audience", signed.(%{"aud" => "other"}),
             {:error,
              {:invalid_jwt, "invalid aud claim: token is intended for another application"}}},
            {"garbage", "garbage", {:error, {:invalid_jwt, "invalid token format"}}},
            {"nothing", "", {:error, {:invalid_jwt, "invalid token format"}}}
          ] do
        assert {name, exchange.(token)} == {name, answer}
      end
    end

    test "a refusal of the provider is an error", %{provider: provider} do
      Provider.expect_fetch_token_failure(provider, %{"error" => "invalid_grant"})

      assert OIDC.get_api_token() == {:error, {401, ~s({"error":"invalid_grant"})}}
      assert OIDC.refresh_token("r") == {:error, {401, ~s({"error":"invalid_grant"})}}
    end

    test "the address of the sign-in page", %{url: url} do
      {:ok, {state, verifier, address}} = OIDC.authorization_uri("https://localhost/back")

      challenge = Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false)

      assert [address, query] = String.split(address, "?")
      assert address == url <> "/protocol/openid-connect/auth"

      assert params(query) == [
               {"client_id", "client"},
               {"code_challenge", challenge},
               {"code_challenge_method", "S256"},
               {"redirect_uri", "https://localhost/back"},
               {"response_type", "code"},
               {"scope", "openid email profile"},
               {"state", state}
             ]
    end

    test "a provider that can't be reached is an error", %{provider: provider} do
      Bypass.down(provider)

      assert {:error, %{reason: :econnrefused}} = OIDC.authorization_uri("https://localhost/back")

      assert {:error, %{reason: :econnrefused}} =
               OIDC.exchange_code("c", "v", "https://localhost")

      assert {:error, %{reason: :econnrefused}} = OIDC.refresh_token("r")
      assert {:error, %{reason: :econnrefused}} = OIDC.get_api_token()
      assert OIDC.end_session_uri("t", "https://localhost") == {:ok, "https://localhost"}

      for page <- ["/oidc/login", "/root/login"] do
        conn =
          :get
          |> Plug.Test.conn(page)
          |> Plug.Conn.put_req_header("x-forwarded-proto", "https")
          |> Guard.Id.Api.call(Guard.Id.Api.init([]))

        assert {conn.status, conn.resp_body =~ "Error occurred"} == {404, true}
      end
    end
  end

  describe "users" do
    setup %{provider: provider} do
      expect_token(provider, %{"access_token" => "a"})
      :ok
    end

    test "are created with a password that the provider can read", %{provider: provider} do
      test = self()

      Bypass.expect(provider, "POST", "/manage/users", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:headers, Map.new(conn.req_headers)})
        send(test, {:user, body})

        conn
        |> Plug.Conn.put_resp_header("location", "http://localhost/users/new-id")
        |> Plug.Conn.resp(201, "")
      end)

      {:ok, client} = Api.client()
      password = [password: "p4ssw0rd Žar", temporary: false]
      assert Api.create_oidc_user(client, @user, password_data: password) == {:ok, "new-id"}

      assert_receive {:headers, headers}
      assert headers["authorization"] == "Bearer a"
      assert headers["x-forwarded-proto"] == "https"
      assert headers["content-type"] == "application/json"

      assert_receive {:user, body}
      {[credential], user} = body |> Jason.decode!() |> Map.pop!("credentials")

      assert user == %{
               "email" => "zoë@b.co",
               "emailVerified" => true,
               "enabled" => true,
               "federatedIdentities" => [],
               "firstName" => "Zoë",
               "lastName" => "van Dyk",
               "username" => "zoë@b.co"
             }

      {data, credential} = Map.pop!(credential, "credentialData")
      {secret, credential} = Map.pop!(credential, "secretData")

      assert credential == %{
               "temporary" => false,
               "type" => "password",
               "userLabel" => "My password"
             }

      assert Jason.decode!(data) == %{
               "algorithm" => "argon2",
               "hashIterations" => 5,
               "additionalParameters" => %{
                 "hashLength" => ["32"],
                 "memory" => ["8192"],
                 "parallelism" => ["1"],
                 "type" => ["id"],
                 "version" => ["1.3"]
               }
             }

      assert %{"value" => value, "salt" => salt} = Jason.decode!(secret)
      assert byte_size(Base.decode64!(salt)) == 16
      assert Base.decode64!(value) == hash("p4ssw0rd Žar", Base.decode64!(salt))
    end

    test "an expired token is replaced and the request is sent again", %{provider: provider} do
      test = self()
      {:ok, client} = Api.client()
      expect_token(provider, %{"access_token" => "b"})

      Bypass.expect(provider, "GET", "/manage/users/1", fn conn ->
        [authorization] = Plug.Conn.get_req_header(conn, "authorization")
        send(test, {:request, authorization})

        if authorization == "Bearer b",
          do: json(conn, 200, ~s({"id":"1","email":"a@b.co","firstName":"Zoë"})),
          else: json(conn, 401, "{}")
      end)

      assert {:ok, %{id: "1", email: "a@b.co", name: "Zoë", github: nil}} =
               Api.get_user(client, "1")

      assert_receive {:request, "Bearer a"}
      assert_receive {:request, "Bearer b"}
    end

    test "a refusal is answered with its text, once", %{provider: provider} do
      test = self()
      {:ok, client} = Api.client()

      Bypass.expect(provider, "POST", "/manage/users", fn conn ->
        send(test, :request)
        json(conn, 409, ~s({"errorMessage":"User exists with same email"}))
      end)

      log =
        capture_log(fn ->
          assert Api.create_oidc_user(client, @user) == {:error, "User exists with same email"}
        end)

      assert log =~ ~s([OIDC API] Error creating user "zoë@b.co")
      assert_receive :request
      refute_receive :request, 700
    end

    test "a provider that can't be reached is an error", %{provider: provider} do
      {:ok, client} = Api.client()
      Bypass.down(provider)

      assert Api.create_oidc_user(client, @user) == {:error, :econnrefused}
    end
  end

  defp params(query), do: query |> URI.query_decoder() |> Enum.sort()

  defp hash(password, salt) do
    password
    |> Argon2.Base.hash_password(salt,
      argon2_type: 2,
      parallelism: 1,
      t_cost: 5,
      m_cost: 13,
      hashlen: 32,
      format: :raw_hash
    )
    |> Base.decode16!(case: :lower)
  end

  defp expect_token(provider, answer) do
    test = self()

    Bypass.expect(provider, "POST", "/protocol/openid-connect/token", fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:token, Plug.Conn.get_req_header(conn, "content-type"), body})
      json(conn, 200, Jason.encode!(answer))
    end)
  end

  defp json(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
