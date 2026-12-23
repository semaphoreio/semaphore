defmodule Auth.JWTTest do
  use ExUnit.Case

  @first_key "first-key-0000000000000000000000000000"
  @second_key "second-key-000000000000000000000000000"

  @claims %{
    "iss" => "https://mcp.semaphoretest.test/mcp/oauth",
    "aud" => "https://mcp.semaphoretest.test",
    "scope" => "mcp",
    "semaphore_user_id" => "user"
  }

  setup do
    System.put_env("MCP_OAUTH_JWT_KEYS", "#{@first_key}, #{@second_key}")
    on_exit(fn -> System.delete_env("MCP_OAUTH_JWT_KEYS") end)
  end

  test "a token that was signed outside of this library" do
    # {"alg":"HS256","typ":"JWT"} and the claims above, exp in 2100, signed with the first key
    token =
      "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9." <>
        "eyJpc3MiOiJodHRwczovL21jcC5zZW1hcGhvcmV0ZXN0LnRlc3QvbWNwL29hdXRoIiwiYXVkIjoiaHR0cHM6Ly9t" <>
        "Y3Auc2VtYXBob3JldGVzdC50ZXN0Iiwic2NvcGUiOiJtY3AiLCJzZW1hcGhvcmVfdXNlcl9pZCI6InVzZXIiLCJl" <>
        "eHAiOjQxMDI0NDQ4MDB9" <>
        ".sWFRxUxjAWoa-2CP4auHKje77QDYSca5iMbjS6H3-lk"

    assert {:ok, "user", claims} = Auth.JWT.validate_mcp_token(token)
    assert claims == Map.put(@claims, "exp", 4_102_444_800)
  end

  test "each configured key is accepted, any other is not" do
    assert {:ok, "user", _} = validate(%{}, @first_key)
    assert {:ok, "user", _} = validate(%{}, @second_key)
    assert {:error, :invalid_signature} = validate(%{}, "another-key-00000000000000000000000000")
    assert {:error, :invalid_signature} = validate(%{}, "")
  end

  test "without a configured key nothing is accepted" do
    for value <- ["", " , "] do
      System.put_env("MCP_OAUTH_JWT_KEYS", value)
      assert {:error, :configuration_error} = validate(%{}, @first_key)
    end
  end

  test "only HS256 is accepted" do
    for algorithm <- ["none", "None", "HS384", "HS512", "RS256", "", nil] do
      header = %{"alg" => algorithm, "typ" => "JWT"}

      for signature <- ["", sign(header, :sha256), sign(header, :sha384), sign(header, :sha512)] do
        token = Enum.join([encode(header), encode(claims()), signature], ".")
        assert {algorithm, Auth.JWT.validate_mcp_token(token)} == {algorithm, invalid()}
      end
    end
  end

  test "a key, a compression or a link in the header is not used" do
    sender_key = "a-key-of-the-sender-000000000000000000"

    for extra <- [
          %{"jwk" => %{"kty" => "oct", "k" => Base.url_encode64(sender_key, padding: false)}},
          %{"jku" => "http://localhost:1/keys"},
          %{"kid" => sender_key},
          %{"zip" => "DEF"},
          %{"enc" => "A128GCM"}
        ] do
      header = Map.merge(%{"alg" => "HS256"}, extra)
      input = "#{encode(header)}.#{encode(claims())}"

      token = "#{input}.#{hmac(:sha256, sender_key, input)}"
      assert {extra, Auth.JWT.validate_mcp_token(token)} == {extra, invalid()}

      token = "#{input}.#{hmac(:sha256, @first_key, input)}"
      assert {:ok, "user", _} = Auth.JWT.validate_mcp_token(token)
    end
  end

  test "an encrypted token or one in another format is not accepted" do
    [header, payload, signature] = %{} |> token(@first_key) |> String.split(".")
    signed = %{"protected" => header, "signature" => signature}

    for text <- [
          "#{encode(%{"alg" => "dir", "enc" => "A128GCM"})}..aaaa.#{payload}.#{signature}",
          "#{header}..aaaa.#{payload}.#{signature}",
          Jason.encode!(Map.put(signed, "payload", payload)),
          Jason.encode!(%{"payload" => payload, "signatures" => [signed]})
        ] do
      assert {text, Auth.JWT.validate_mcp_token(text)} == {text, invalid()}
    end
  end

  test "a changed payload or signature is not accepted" do
    [header, _payload, signature] = %{} |> token(@first_key) |> String.split(".")
    other = encode(claims(%{"semaphore_user_id" => "somebody else"}))

    assert Auth.JWT.validate_mcp_token("#{header}.#{other}.#{signature}") == invalid()
    assert Auth.JWT.validate_mcp_token("#{header}.#{encode(claims())}.") == invalid()
  end

  test "text that is not a token" do
    for text <- ["", ".", "..", "...", "a", "a.b.c", "é.é.é", String.duplicate("a", 10_000)] do
      assert {text, Auth.JWT.validate_mcp_token(text)} == {text, invalid()}
    end
  end

  test "claims" do
    now = System.os_time(:second)

    for {changes, expected} <- [
          {%{"iss" => "https://mcp.other.test/mcp/oauth"}, :invalid_issuer},
          {%{"iss" => nil}, :invalid_issuer},
          {%{"aud" => "https://mcp.other.test"}, :invalid_audience},
          {%{"aud" => ["https://mcp.semaphoretest.test"]}, :invalid_audience},
          {%{"exp" => now - 120}, :token_expired},
          {%{"exp" => nil}, :missing_exp},
          {%{"exp" => "#{now + 120}"}, :missing_exp},
          {%{"scope" => "other"}, :invalid_scope},
          {%{"scope" => ""}, :invalid_scope},
          {%{"semaphore_user_id" => nil}, :missing_user_id},
          {%{"semaphore_user_id" => 1}, :invalid_user_id}
        ] do
      assert {changes, validate(changes, @first_key)} == {changes, {:error, expected}}
    end

    # one minute for clocks that differ, and more than one scope
    assert {:ok, _, _} = validate(%{"exp" => now - 30}, @first_key)
    assert {:ok, _, _} = validate(%{"scope" => "read mcp"}, @first_key)
  end

  defp invalid, do: {:error, :invalid_signature}

  defp validate(changes, key), do: changes |> token(key) |> Auth.JWT.validate_mcp_token()

  defp token(changes, key) do
    header = %{"alg" => "HS256", "typ" => "JWT"}
    input = "#{encode(header)}.#{encode(claims(changes))}"
    "#{input}.#{hmac(:sha256, key, input)}"
  end

  defp sign(header, hash), do: hmac(hash, @first_key, "#{encode(header)}.#{encode(claims())}")

  defp hmac(hash, key, input),
    do: :hmac |> :crypto.mac(hash, key, input) |> Base.url_encode64(padding: false)

  defp claims(changes \\ %{}) do
    @claims |> Map.put("exp", System.os_time(:second) + 3600) |> Map.merge(changes)
  end

  defp encode(map), do: map |> Jason.encode!() |> Base.url_encode64(padding: false)
end
