defmodule Guard.Api.TokenRequestsTest do
  @moduledoc """
  The requests for a new access token as they leave this service, and what each answer of a git
  provider does to the stored tokens. A refresh token works once, so an answer that is read
  wrongly costs the user the connection.
  """

  use Guard.RepoCase, async: false

  alias Guard.FrontRepo.RepoHostAccount

  @json [{"content-type", "application/json; charset=utf-8"}]
  @form [{"content-type", "application/x-www-form-urlencoded; charset=utf-8"}]
  @html [{"content-type", "text/html"}]

  setup do
    before = Application.fetch_env(:guard, :include_instance_config)
    Application.put_env(:guard, :include_instance_config, false)
    Cachex.clear(:oauth_refresh_failure_cache)

    on_exit(fn ->
      case before do
        {:ok, value} -> Application.put_env(:guard, :include_instance_config, value)
        :error -> Application.delete_env(:guard, :include_instance_config)
      end
    end)
  end

  describe "the request" do
    test "to Bitbucket" do
      assert {{:ok, {"new", _}}, request} =
               refresh("bitbucket", {200, @json, ~s({"access_token":"new"})})

      assert {request.method, request.url} ==
               {:post, "https://bitbucket.org/site/oauth2/access_token"}

      assert header(request, "authorization") ==
               basic("bitbucket_client_id:bitbucket_client_secret")

      assert header(request, "content-type") == "application/x-www-form-urlencoded"

      assert request.body |> URI.query_decoder() |> Enum.sort() == [
               {"grant_type", "refresh_token"},
               {"refresh_token", "o/l+d&=ž"}
             ]
    end

    test "to GitLab" do
      assert {{:ok, {"new", _}}, request} =
               refresh("gitlab", {200, @json, ~s({"access_token":"new"})})

      assert {request.method, request.url} == {:post, "https://gitlab.com/oauth/token"}
      assert header(request, "authorization") == basic("gitlab_client_id:gitlab_client_secret")
      assert header(request, "content-type") == "application/json"

      assert %{"grant_type" => "refresh_token", "refresh_token" => "o/l+d&=ž", "scope" => _} =
               Jason.decode!(request.body)
    end

    test "to GitHub" do
      assert {{:ok, {"new", _}}, request} = refresh("github", {200, @form, "access_token=new"})

      assert {request.method, request.url} ==
               {:post, "https://github.com/login/oauth/access_token"}

      assert request.body in [nil, ""]
      assert header(request, "authorization") == nil

      # What goes over the wire is the address with these values
      query = Tesla.build_url(request.url, request.query) |> URI.parse() |> Map.fetch!(:query)

      assert query |> URI.query_decoder() |> Enum.sort() == [
               {"client_id", "github_client_id"},
               {"client_secret", "github_client_secret"},
               {"grant_type", "refresh_token"},
               {"refresh_token", "o/l+d&=ž"}
             ]
    end
  end

  # The answer, the result, and the tokens that are stored after it
  @kept {"old", "o/l+d&=ž", false}
  @revoked {"old", "o/l+d&=ž", true}
  @unavailable [{:error, :transient}, {:error, :network_error}]

  for provider <- ["bitbucket", "gitlab", "github"] do
    describe "an answer of #{provider}" do
      @describetag provider: provider

      test "with new tokens", %{provider: provider} do
        json = ~s({"access_token":"new","refresh_token":"n/e+w=","expires_in":7200,"other":[1]})
        {result, _} = refresh(provider, {200, @json, json})
        assert {:ok, {"new", expires_at}} = result
        assert_in_delta DateTime.to_unix(expires_at), System.os_time(:second) + 7_200, 5
        assert stored() == {"new", "n/e+w=", false}
      end

      test "without a new refresh token keeps the old one", %{provider: provider} do
        {result, _} = refresh(provider, {200, @json, ~s({"access_token":"new"})})
        assert {:ok, {"new", _}} = result
        assert stored() == {"new", "o/l+d&=ž", false}
      end

      test "that says that the access is gone", %{provider: provider} do
        for error <- ["invalid_grant", "bad_refresh_token"], status <- [200, 400, 401] do
          answer = {status, @json, ~s({"error":"#{error}","error_description":"no"})}
          {result, _} = refresh(provider, answer)

          assert {error, status, result, stored()} ==
                   {error, status, {:error, :revoked}, @revoked}
        end
      end

      test "that isn't a refusal changes nothing", %{provider: provider} do
        for answer <- [
              {200, @json, ""},
              {200, @json, "{}"},
              {200, @json, "[]"},
              {200, @json, ~s({"access_token":)},
              {200, @json, ~s({"access_token":""})},
              {200, @html, "<html>"},
              {204, [], ""},
              {302, @html, ""},
              {400, @json, ~s({"error":"invalid_request"})},
              {400, @json, ~s({"error":)},
              {401, @json, ~s({"error":"invalid_client"})},
              {403, @html, "<html>invalid_grant</html>"},
              {429, @html, "slow down"},
              {500, @json, ~s({"error":"server"})},
              {502, @html, "<html>"},
              :timeout,
              :econnrefused,
              :closed
            ] do
          {result, _} = refresh(provider, answer)
          assert {answer, result in @unavailable, stored()} == {answer, true, @kept}
        end
      end
    end
  end

  test "an answer of GitHub as a form" do
    body = "access_token=n%2Few&expires_in=28800&refresh_token=r%2Bn+x&scope=&token_type=bearer"
    {{:ok, {"n/ew", expires_at}}, _} = refresh("github", {200, @form, body})
    assert_in_delta DateTime.to_unix(expires_at), System.os_time(:second) + 28_800, 5
    assert stored() == {"n/ew", "r+n x", false}

    body = "error=bad_refresh_token&error_description=The+refresh+token+is+incorrect"
    assert {{:error, :revoked}, _} = refresh("github", {200, @form, body})
    assert stored() == @revoked
  end

  # Returns the result and the request that asked for the token.
  defp refresh(provider, answer) do
    test = self()
    Cachex.clear(:oauth_refresh_failure_cache)
    Guard.FrontRepo.delete_all(RepoHostAccount)

    Tesla.Mock.mock(fn
      %{method: :get} ->
        {:ok, %Tesla.Env{status: 401, body: ""}}

      %{method: :post} = request ->
        send(test, {:request, request})

        case answer do
          {status, headers, body} ->
            {:ok, %Tesla.Env{status: status, headers: headers, body: body}}

          reason ->
            {:error, reason}
        end
    end)

    {:ok, account} =
      Support.Members.insert_repo_host_account(
        repo_host: provider,
        login: "l",
        token: "old",
        refresh_token: "o/l+d&=ž",
        token_expires_at: Support.Members.invalid_expires_at(),
        revoked: false
      )

    result =
      case provider do
        "bitbucket" -> RepoHostAccount.get_bitbucket_token(account)
        "gitlab" -> RepoHostAccount.get_gitlab_token(account)
        "github" -> RepoHostAccount.get_github_token(account)
      end

    assert_received {:request, request}
    {result, request}
  end

  defp stored do
    account = Guard.FrontRepo.one!(RepoHostAccount)
    {account.token, account.refresh_token, account.revoked}
  end

  defp header(request, name) do
    Enum.find_value(request.headers, fn {key, value} ->
      if String.downcase(key) == name, do: value
    end)
  end

  defp basic(credentials), do: "Basic " <> Base.encode64(credentials)
end
