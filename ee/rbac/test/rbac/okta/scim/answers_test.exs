defmodule Rbac.Okta.Scim.AnswersTest do
  @moduledoc """
  The answers to the systems that create and change users here: status, headers and body.
  """

  use Rbac.RepoCase

  import Mock

  alias Rbac.Okta.Scim.Token
  alias Rbac.Repo.OktaUser

  @url "http://localhost:4002/okta/scim/Users"
  @token "a-token-of-the-older-version-0123456789"
  @token_hash "Wt2s87vgl7lyl8xpLjcJeaY2Ofb6Y6Mn/PhNA1+6dPQ="
  @limit 8_000_000

  setup do
    org = Ecto.UUID.generate()
    {:ok, integration} = Support.Factories.OktaIntegration.insert(org_id: org)

    {:ok, _} =
      integration
      |> Ecto.Changeset.change(scim_token_hash: @token_hash)
      |> Rbac.Repo.update()

    {:ok, org: org, integration: integration}
  end

  # The provisioner isn't started here, so nothing but the answer depends on these requests.
  setup_with_mocks([
    {Rbac.Okta.Scim.Provisioner, [:passthrough], perform_now: fn _ -> :ok end}
  ]) do
    :ok
  end

  test "a user is created, read, found, replaced and switched off", %{org: org} do
    payload = %{
      "schemas" => ["urn:ietf:params:scim:schemas:core:2.0:User"],
      "userName" => "zoë@example.com",
      "displayName" => "Zoë 日本",
      "active" => true,
      "emails" => [%{"primary" => true, "value" => " Zoe@Example.com "}],
      "name" => %{"familyName" => "", "givenName" => "Zoë"},
      "password" => "secret",
      "groups" => []
    }

    created = request(:post, @url, payload, org)
    [user] = Rbac.Repo.all(OktaUser)
    assert user.email == "zoe@example.com"
    assert user.payload == payload

    expected =
      ~s({"id":"#{user.id}","meta":{"resourceType":"User"},"active":true,) <>
        ~s("displayName":"Zoë 日本","emails":[{"primary":true,"value":" Zoe@Example.com "}],) <>
        ~s("groups":[],"name":{"familyName":"","givenName":"Zoë"},) <>
        ~s("schemas":["urn:ietf:params:scim:schemas:core:2.0:User"],"userName":"zoë@example.com"})

    assert answer(created) == {201, "application/json; charset=utf-8", expected}

    assert answer(request(:get, @url <> "/" <> user.id, "", org)) ==
             {200, "application/json; charset=utf-8", expected}

    list = fn resources, total ->
      ~s({"Resources":[#{resources}],"itemsPerPage":#{total},) <>
        ~s("schemas":["urn:ietf:params:scim:api:messages:2.0:ListResponse"],) <>
        ~s("startIndex":1,"totalResults":#{total}})
    end

    for {filter, resources, total} <- [
          {~s(userName eq "zoë@example.com"), expected, 1},
          {~s(userName eq "Zoë@example.com"), "", 0},
          {~s(userName eq ""), "", 0},
          {~s(externalId eq "x"), expected, 1}
        ] do
      query = URI.encode_query(%{startIndex: 1, count: 100, filter: filter})

      assert {filter, answer(request(:get, @url <> "?" <> query, "", org))} ==
               {filter, {200, "application/json; charset=utf-8", list.(resources, total)}}
    end

    off = %{payload | "active" => false, "displayName" => "Zoë"}
    {status, _type, body} = answer(request(:put, @url <> "/" <> user.id, off, org))
    assert status == 200
    assert Map.drop(Jason.decode!(body), ["id", "meta"]) == Map.delete(off, "password")
    assert Rbac.Repo.get(OktaUser, user.id).payload == off
  end

  test "a user that doesn't exist", %{org: org} do
    body =
      ~s({"detail":"User not found","schemas":["urn:ietf:params:scim:api:messages:2.0:Error"],) <>
        ~s("status":404})

    url = @url <> "/" <> Ecto.UUID.generate()

    for {method, payload} <- [get: "", put: %{"emails" => []}] do
      assert answer(request(method, url, payload, org)) ==
               {404, "application/json; charset=utf-8", body}
    end
  end

  test "a token is known by its hash, and every other one is refused", %{org: org} do
    assert Base.encode64(Token.hash(@token)) == @token_hash
    assert request(:get, @url, "", org).status_code == 200

    refused = {401, "text/plain; charset=utf-8", "Unathorized"}

    for authorization <- [
          "Bearer " <> @token <> "a",
          "Bearer " <> String.upcase(@token),
          "Bearer " <> String.slice(@token, 0, 29),
          "Bearer  " <> @token,
          "bearer " <> @token,
          "Basic " <> @token,
          "Bearer ",
          @token
        ] do
      answer = request(:get, @url, "", org, authorization: authorization)
      assert {authorization, answer(answer)} == {authorization, refused}
    end

    assert answer(request(:get, @url, "", Ecto.UUID.generate())) == refused
    assert answer(request(:get, @url, "", "x")) == {500, "", ""}
  end

  test "requests that can't be read", %{org: org} do
    for {name, method, url, body, status} <- [
          {"broken JSON", :post, @url, "{", 500},
          {"text that is not UTF-8", :post, @url, <<?", 0xE9, ?">>, 500},
          {"another path", :get, "http://localhost:4002/other", "", 401},
          {"another method", :delete, @url <> "/1", "", 401},
          {"a query that is not UTF-8", :get, @url <> "?a=%FF", "", 500}
        ] do
      assert {name, request(method, url, body, org).status_code} == {name, status}
    end
  end

  # The limit is compared after each part that was read, so a body that is a little larger can
  # still pass.
  test "the size of a body", %{org: org} do
    body = fn size -> ~s({"a":") <> String.duplicate("a", size - 8) <> ~s("}) end
    options = [authorization: "Bearer x"]

    assert request(:post, @url, body.(1_200_000), org, options).status_code == 401
    assert request(:post, @url, body.(@limit), org, options).status_code == 401
    assert request(:post, @url, body.(@limit + 2_000_000), org, options).status_code == 500
  end

  defp request(method, url, body, org, options \\ []) do
    body = if is_binary(body), do: body, else: Jason.encode!(body)

    headers = [
      "Content-Type": "application/json",
      "x-semaphore-org-id": org,
      Authorization: options[:authorization] || "Bearer " <> @token
    ]

    HTTPoison.request!(method, url, body, headers, recv_timeout: 20_000)
  end

  defp answer(response) do
    type = for {"content-type", value} <- response.headers, do: value
    {response.status_code, Enum.join(type), response.body}
  end
end
