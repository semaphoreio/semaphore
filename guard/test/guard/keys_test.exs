defmodule Guard.KeysTest do
  @moduledoc """
  Hashes and tokens that are stored, or that another program checks. They must not depend on the
  version of a library, so the expected values here are fixed, or computed without that library.
  """

  use Guard.RepoCase, async: false

  alias Guard.McpOAuth.{Computers, JWT, PKCE}

  @user_id "7a1c3cd8-0d4c-4d0c-8a4c-3f4d3a1b2c5e"

  test "the hash of an API token" do
    assert Guard.AuthenticationToken.hash_token("7PkQBPx-A217OXG43lfM") ==
             "7ad29ca0df9bd4f99613fa845ce7a0584e3ddb55392975ea3e380ea701b353fe"
  end

  test "the hash of a password" do
    options = [argon2_type: 2, parallelism: 1, t_cost: 5, m_cost: 13, hashlen: 32]

    assert Argon2.Base.hash_password("p4ssw0rd Žar", "0123456789abcdef", [
             {:format, :raw_hash} | options
           ]) == "0543a0df33b23bd5d9468c354393a739abebcee2ea11094df5188fa43d627d79"
  end

  test "the password that the identity provider gets" do
    credential = Guard.Api.OIDC.get_oidc_credential(password: "p4ssw0rd Žar", temporary: false)
    assert %{type: "password", userLabel: "My password", temporary: false} = credential

    assert Jason.decode!(credential.credentialData) == %{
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

    assert %{"value" => value, "salt" => salt, "additionalParameters" => %{}} =
             Jason.decode!(credential.secretData)

    salt = Base.decode64!(salt)
    assert byte_size(salt) == 16
    options = [argon2_type: 2, parallelism: 1, t_cost: 5, m_cost: 13, hashlen: 32]
    hash = Argon2.Base.hash_password("p4ssw0rd Žar", salt, [{:format, :raw_hash} | options])
    assert Base.decode64!(value) == Base.decode16!(hash, case: :lower)
  end

  # The example of RFC 7636, appendix B
  test "the proof of a sign-in" do
    verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
    assert PKCE.verify(verifier, challenge)
    refute PKCE.verify(verifier <> "a", challenge)
    refute PKCE.verify(verifier, challenge <> "=")
    refute PKCE.verify(nil, challenge)
  end

  describe "a token for an app" do
    test "is signed with the first key" do
      put_env("MCP_OAUTH_JWT_KEYS", " first , second")
      before = System.os_time(:second)
      assert {:ok, token} = JWT.create_token(%{user_id: @user_id}, ttl_seconds: 60)

      [header, claims, signature] = String.split(token, ".")
      hmac = :crypto.mac(:hmac, :sha256, "first", header <> "." <> claims)
      assert Base.url_decode64!(signature, padding: false) == hmac
      assert decode(header) == %{"alg" => "HS256", "typ" => "JWT"}

      {[expires, issued, id], claims} = claims |> decode() |> pop_all(["exp", "iat", "jti"])
      assert issued in before..System.os_time(:second)
      assert expires == issued + 60
      assert {:ok, _} = Ecto.UUID.cast(id)

      assert claims == %{
               "aud" => "https://mcp.localhost",
               "iss" => "https://mcp.localhost/mcp/oauth",
               "nbf" => issued,
               "scope" => "mcp",
               "semaphore_user_id" => @user_id,
               "sub" => @user_id
             }
    end

    test "isn't made without a key" do
      for keys <- ["", " , "] do
        put_env("MCP_OAUTH_JWT_KEYS", keys)
        assert JWT.create_token(%{user_id: @user_id}) == {:error, :no_signing_key}
      end
    end
  end

  describe "a token for the client that is configured" do
    setup do
      key = :public_key.generate_key({:rsa, 2048, 65_537})
      pem = :public_key.pem_encode([:public_key.pem_entry_encode(:RSAPrivateKey, key)])

      put_env("COMPUTERS_OAUTH_CLIENT_ID", "client")
      put_env("COMPUTERS_OAUTH_CLIENT_SECRET", "secret")
      put_env("COMPUTERS_OAUTH_REDIRECT_URIS", "https://a.example/cb")
      put_env("COMPUTERS_OAUTH_AUDIENCE", "https://api.example")
      put_env("COMPUTERS_OAUTH_SIGNING_KEY", String.replace(pem, "\n", "\\n"))

      # RSAPrivateKey: version, modulus, public exponent, and the private parts
      {:ok, pem: pem, modulus: elem(key, 2), exponent: elem(key, 3)}
    end

    test "can be checked with the key that is published", %{modulus: modulus, exponent: exponent} do
      [n, e] = for number <- [modulus, exponent], do: encode(:binary.encode_unsigned(number))
      thumbprint = :crypto.hash(:sha256, ~s({"e":"#{e}","kty":"RSA","n":"#{n}"}))
      kid = encode(thumbprint)

      assert Computers.jwks() == [
               %{
                 "alg" => "RS256",
                 "e" => e,
                 "kid" => kid,
                 "kty" => "RSA",
                 "n" => n,
                 "use" => "sig"
               }
             ]

      assert {:ok, token} = Computers.create_token(@user_id)
      [header, claims, signature] = String.split(token, ".")
      assert decode(header) == %{"alg" => "RS256", "kid" => kid, "typ" => "JWT"}

      assert %{"aud" => "https://api.example", "scope" => "computers", "sub" => @user_id} =
               decode(claims)

      public_key = {:RSAPublicKey, modulus, exponent}
      signature = Base.url_decode64!(signature, padding: false)
      assert :public_key.verify(header <> "." <> claims, :sha256, signature, public_key)
    end

    test "needs an RSA private key", %{pem: pem} do
      assert Computers.client("client").redirect_uris == ["https://a.example/cb"]
      assert Computers.valid_secret?("secret")
      refute Computers.valid_secret?("Secret")

      for value <- ["", "garbage", String.replace(pem, "RSA PRIVATE", "PRIVATE")] do
        put_env("COMPUTERS_OAUTH_SIGNING_KEY", value)
        assert Computers.client("client") == nil
        assert Computers.jwks() == []
        assert Computers.create_token(@user_id) == {:error, :no_computers_client}
      end
    end
  end

  defp put_env(name, value) do
    before = System.get_env(name)
    System.put_env(name, value)

    on_exit(fn ->
      if before, do: System.put_env(name, before), else: System.delete_env(name)
    end)
  end

  defp pop_all(map, keys), do: Enum.map_reduce(keys, map, &Map.pop!(&2, &1))
  defp encode(bytes), do: Base.url_encode64(bytes, padding: false)
  defp decode(part), do: part |> Base.url_decode64!(padding: false) |> Jason.decode!()
end
