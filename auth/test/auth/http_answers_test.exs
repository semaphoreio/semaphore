defmodule Auth.HttpAnswersTest do
  @moduledoc """
  Requests as bytes on a socket, through the web server and the router, and the complete answer.
  """

  use ExUnit.Case

  alias InternalApi.Auth.AuthenticateResponse
  alias InternalApi.Organization.DescribeResponse

  @user "11111111-2222-4333-8444-555555555555"
  @domain "semaphoretest.test"
  @client "203.0.113.9"

  @anonymous [{"x-semaphore-user-anonymous", "true"}, {"x-semaphore-user-id", ""}]
  @signed_in [{"x-semaphore-user-anonymous", "false"}, {"x-semaphore-user-id", @user}]
  @delete_cookie {"set-cookie",
                  "_s2_something_=; path=/; domain=.semaphoretest.test; " <>
                    "expires=Thu, 01 Jan 1970 00:00:00 GMT; max-age=0; HttpOnly"}

  @organizations %{
    "rt" => %{},
    "okta-only" => %{allowed_id_providers: ["okta"]},
    "github-only" => %{allowed_id_providers: ["GitHub"]},
    "one-address" => %{ip_allow_list: ["203.0.113.9"]},
    "other-address" => %{ip_allow_list: ["203.0.113.10"]},
    "range" => %{ip_allow_list: ["203.0.113.0/24"]},
    "range-host-bits" => %{ip_allow_list: ["203.0.113.77/24"]},
    "ipv6" => %{ip_allow_list: ["2001:db8:1::/48"]},
    "broken-entries" => %{ip_allow_list: ["garbage", "10.0.0.0/99", "", "/", "203.0.113.9"]},
    "only-broken" => %{ip_allow_list: ["garbage/8"]}
  }

  setup do
    FunRegistry.set!(Fake.OrganizationService, :describe, fn req, _ ->
      case Map.fetch(@organizations, req.org_username) do
        {:ok, settings} ->
          %DescribeResponse{
            status: %InternalApi.ResponseStatus{code: :OK},
            organization:
              struct!(
                InternalApi.Organization.Organization,
                Map.merge(
                  %{org_id: "id-of-#{req.org_username}", org_username: req.org_username},
                  settings
                )
              )
          }

        :error ->
          raise GRPC.RPCError, status: :not_found, message: "not found"
      end
    end)

    FunRegistry.set!(Fake.AuthenticationService, :authenticate, fn
      %{token: "valid"}, _ ->
        %AuthenticateResponse{
          authenticated: true,
          user_id: @user,
          id_provider: :ID_PROVIDER_API_TOKEN
        }

      _, _ ->
        %AuthenticateResponse{authenticated: false}
    end)

    FunRegistry.set!(Fake.AuthenticationService, :authenticate_with_cookie, fn
      %{cookie: "valid"}, _ ->
        %AuthenticateResponse{
          authenticated: true,
          user_id: @user,
          id_provider: :ID_PROVIDER_OKTA,
          ip_address: @client,
          user_agent: "browser"
        }

      _, _ ->
        %AuthenticateResponse{authenticated: false}
    end)

    FunRegistry.set!(Fake.FeatureService, :list_organization_features, fn _, _ ->
      %InternalApi.Feature.ListOrganizationFeaturesResponse{}
    end)

    Cachex.reset(:grpc_api_cache)
    Cachex.reset(:feature_provider_cache)
    :ok
  end

  test "an answer that lets the request through, byte by byte" do
    assert raw("rt", "/exauth/projects", ["Cookie: _s2_something_=valid"]) ==
             lines([
               "HTTP/1.1 200 OK",
               "cache-control: max-age=0, private, must-revalidate",
               "connection: close",
               "content-length: 0",
               "date: X",
               "server: Cowboy",
               "x-semaphore-org-id: id-of-rt",
               "x-semaphore-org-username: rt",
               "x-semaphore-user-anonymous: false",
               "x-semaphore-user-id: #{@user}",
               "",
               ""
             ])
  end

  test "an answer that sends the browser to the login page, byte by byte" do
    assert raw("me", "/exauth/a%20b?c=d&e", []) ==
             lines([
               "HTTP/1.1 302 Found",
               "cache-control: max-age=0, private, must-revalidate",
               "connection: close",
               "content-length: 112",
               "date: X",
               "location: https://id.semaphoretest.test?redirect_to=" <>
                 "http%3A%2F%2Fme.semaphoretest.test%2Fa%2520b%3Fc%3Dd%26e",
               "server: Cowboy",
               "",
               "Redirected to https://id.semaphoretest.test?redirect_to=" <>
                 "http%3A%2F%2Fme.semaphoretest.test%2Fa%2520b%3Fc%3Dd%26e"
             ])
  end

  test "a missing MCP token, byte by byte" do
    assert raw("mcp", "/exauth/mcp", []) ==
             lines([
               "HTTP/1.1 401 Unauthorized",
               "cache-control: max-age=0, private, must-revalidate",
               "connection: close",
               "content-length: 78",
               "content-type: application/json; charset=utf-8",
               "date: X",
               "server: Cowboy",
               ~s(www-authenticate: Bearer resource_metadata=) <>
                 ~s("https://mcp.semaphoretest.test/.well-known/oauth-protected-resource"),
               "",
               ~s({"error":"unauthorized","error_description":"Bearer token or oauth2 required"})
             ])
  end

  @cookie "Cookie: _s2_something_=valid"
  @bad_cookie "Cookie: _s2_something_=wrong"
  @token "Authorization: Token valid"
  @bad_token "Authorization: Token wrong"

  # {host, method and path, header lines, status, headers beyond the ones every answer has}
  @answers [
    # probes
    {"rt", "GET /", [], 200, @anonymous},
    {"rt", "GET /is_alive", [], 200, @anonymous},
    {"rt", "GET /exauth/is_alive", [], 200, @anonymous},
    {"rt", "GET /exauth/ambassador/v0/check_ready", [], 200, @anonymous},
    # pages of an organization
    {"rt", "GET /exauth/x", [], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/x", [@cookie], 200, {:org, "rt", @signed_in}},
    {"rt", "GET /exauth/x", [@bad_cookie], 200, {:org, "rt", @anonymous ++ [@delete_cookie]}},
    {"rt", "GET /exauth/x", [@token], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/x", [@bad_token], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/x", [@token, @cookie], 200, {:org, "rt", @signed_in}},
    {"rt", "DELETE /exauth/x", [@cookie], 200, {:org, "rt", @signed_in}},
    {"unknown", "GET /exauth/x", [@cookie], 302, :login},
    {"okta-only", "GET /exauth/x", [@cookie], 200, {:org, "okta-only", @signed_in}},
    {"github-only", "GET /exauth/x", [@cookie], 302, {:sso, "github-only", "/x"}},
    # the API accepts a token, never a cookie
    {"rt", "GET /exauth/api/v1/x", [], 401, []},
    {"rt", "GET /exauth/api/v1/x", [@cookie], 401, []},
    {"rt", "GET /exauth/api/v1/x", [@token], 200, {:org, "rt", @signed_in}},
    {"rt", "GET /exauth/api/v1/x", [@bad_token], 401, []},
    {"rt", "GET /exauth/api/v1/x", [@bad_token, @cookie], 401, []},
    {"unknown", "GET /exauth/api/v1/x", [@token], 404, []},
    {"okta-only", "GET /exauth/api/v1/x", [@token], 401, []},
    # spellings of the Authorization header
    {"rt", "GET /exauth/api/v1/x", ["Authorization: Bearer valid"], 200,
     {:org, "rt", @signed_in}},
    {"rt", "GET /exauth/api/v1/x", ["AUTHORIZATION: Token valid"], 200, {:org, "rt", @signed_in}},
    {"rt", "GET /exauth/api/v1/x", ["Authorization: token valid"], 401, []},
    {"rt", "GET /exauth/api/v1/x", ["Authorization: Token  valid"], 401, []},
    {"rt", "GET /exauth/api/v1/x", ["Authorization: Token"], 401, []},
    {"rt", "GET /exauth/api/v1/x", ["Authorization:"], 401, []},
    {"rt", "GET /exauth/api/v1/x", ["Authorization: Basic valid"], 401, []},
    {"rt", "GET /exauth/api/v1/x", ["Authorization: Token välid"], 401, []},
    {"rt", "GET /exauth/api/v1/x", [@token, @token], 401, []},
    {"rt", "GET /exauth/api/v1/x", [@bad_token, @token], 401, []},
    # public routes of an organization
    {"rt", "GET /exauth/badges", [], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/.well-known/jwks", [], 200, {:org, "rt", @anonymous}},
    {"rt", "POST /exauth/okta/auth", [], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/okta/scim/Users", [], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/api/v1/self_hosted_agents/x", [], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/api/v1/logs/x", [], 200, {:org, "rt", @anonymous}},
    {"rt", "GET /exauth/api/v1/artifacts/x", [], 200, {:org, "rt", @anonymous}},
    {"unknown", "GET /exauth/api/v1/artifacts/x", [], 401, []},
    {"rt", "POST /exauth/hooks/bitbucket", [], 200, {:org, "rt", @anonymous}},
    {"unknown", "POST /exauth/hooks/bitbucket", [], 404, []},
    # hosts without an organization
    {"id", "GET /exauth/x", [], 200, @anonymous},
    {"id", "GET /exauth/x", [@cookie], 200, @signed_in},
    {"id", "GET /exauth/x", [@token], 200, @anonymous},
    {"id", "GET /exauth/api/v1/x", [@cookie], 404, []},
    {"id", "GET /exauth/resources/abcde/login/x", [], 200, @anonymous},
    {"id", "GET /exauth/resources/abcde/other/x", [@cookie], 302, :login},
    {"me", "GET /exauth/x", [@cookie], 200, @signed_in},
    {"me", "GET /exauth/x", [@token], 302, {:login_from, "me", "/x", []}},
    {"me", "GET /exauth/api/v1alpha/organizations", [@token], 200, @signed_in},
    {"me", "GET /exauth/api/v1alpha/organizations", [@bad_token], 401, []},
    {"hooks", "POST /exauth/github", [], 200, @anonymous},
    {"mcp", "GET /exauth/mcp/oauth/authorize", [@cookie], 200, @signed_in},
    {"mcp", "GET /exauth/mcp/oauth/authorize", [@token], 302,
     {:login_from, "mcp", "/mcp/oauth/authorize", []}},
    {"mcp", "GET /exauth/mcp/x", [@token], 200, @signed_in},
    # identity headers from the client
    {"rt", "GET /exauth/x", ["X-Semaphore-User-Id: #{@user}"], 404, []},
    {"rt", "GET /exauth/x", ["x-semaphore-user-anonymous: false"], 404, []},
    {"rt", "GET /exauth/x", ["X-SEMAPHORE-ORG-ID: a", "x-semaphore-org-id: b"], 404, []},
    {"rt", "GET /exauth/x", ["x-semaphore: a"], 404, []},
    {"rt", "GET /exauth/api/v1/x", [@token, "X-Semaphore-User-Id: a"], 404, []},
    {"id", "GET /exauth/x", ["x-semaphore-anything:"], 404, []},
    # which path decides
    {"rt", "GET /exauth/api%2Fv1/x", [@cookie], 401, []},
    {"rt", "GET /exauth/%61pi/v1/x", [@cookie], 401, []},
    {"rt", "GET /exauth//api/v1/x", [@cookie], 401, []},
    {"rt", "GET //exauth/api/v1/x", [@cookie], 401, []},
    {"rt", "GET /exauth/x?y=%zz", [@cookie], 200, {:org, "rt", @signed_in}}
  ]

  for {{host, request, headers, status, expected}, index} <- Enum.with_index(@answers) do
    @case {host, request, headers, status, expected}
    test "answer #{index}: #{host} #{request} #{inspect(headers)}" do
      {host, request, headers, status, expected} = @case
      [method, path] = String.split(request, " ")

      assert answer(host, path, headers, method: method) == {status, expected(expected)}
    end
  end

  test "the host decides with a port, in upper case and with a dot at the end" do
    signed_in = {200, expected({:org, "rt", @signed_in})}

    assert answer(nil, "/exauth/x", ["Host: rt.#{@domain}:8080", @cookie]) == signed_in
    assert answer(nil, "/exauth/x", ["Host: RT.#{@domain}", @cookie]) == signed_in
    assert {302, _} = answer(nil, "/exauth/x", ["Host: rt.#{@domain}.", @cookie])
    assert {302, _} = answer(nil, "/exauth/x", ["Host: rt.other.test", @cookie])
  end

  describe "address of the client" do
    test "only an address from the allow list is let through" do
      for {org, allowed?} <- [
            {"one-address", true},
            {"other-address", false},
            {"range", true},
            {"range-host-bits", true},
            {"ipv6", false},
            {"broken-entries", true},
            {"only-broken", false}
          ],
          {path, headers} <- [
            {"/exauth/x", [@cookie]},
            {"/exauth/api/v1/x", [@token]},
            {"/exauth/badges", []},
            {"/exauth/api/v1/artifacts/x", []}
          ] do
        {status, _} = answer(org, path, headers)
        assert {org, path, status} == {org, path, if(allowed?, do: 200, else: 404)}
      end
    end

    test "comes from the last address that is not a proxy" do
      for {forwarded, status} <- [
            {["X-Forwarded-For: 203.0.113.9"], 200},
            {["X-Forwarded-For: 198.51.100.1, 203.0.113.9"], 200},
            {["X-Forwarded-For: 203.0.113.9, 198.51.100.1"], 404},
            {["X-Forwarded-For: 203.0.113.9, 127.0.0.1"], 200},
            {["X-Forwarded-For: 203.0.113.9, 10.1.2.3"], 200},
            {["X-Forwarded-For: 198.51.100.1", "X-Forwarded-For: 203.0.113.9"], 200},
            {["X-Forwarded-For: 203.0.113.9, garbage"], 200},
            {["X-Forwarded-For: garbage"], 404},
            {["X-Forwarded-For: 2001:db8::1"], 404},
            {["X-Forwarded-For:"], 404},
            {[], 404}
          ] do
        assert {forwarded, status} ==
                 {forwarded, elem(answer("one-address", "/exauth/badges", forwarded, ip: nil), 0)}
      end
    end

    test "an IPv6 client matches an IPv6 range" do
      headers = &["X-Forwarded-For: #{&1}"]

      assert {200, _} =
               answer("ipv6", "/exauth/badges", headers.("2001:db8:1:2::5"), ip: nil)

      assert {404, _} = answer("ipv6", "/exauth/badges", headers.("2001:db8:2::5"), ip: nil)
    end

    test "is in the page that refuses the request" do
      assert raw("other-address", "/exauth/x", []) =~
               "from your current IP address (203.0.113.9) due to the security settings"
    end
  end

  describe "limits and broken requests" do
    test "length of the request line and of a header" do
      assert status("/exauth/" <> String.duplicate("a", 7900), []) == 200
      assert status("/exauth/" <> String.duplicate("a", 9000), []) == 414
      assert status("/exauth/x", ["X-Long: " <> String.duplicate("a", 4000)]) == 200
      assert status("/exauth/x", ["X-Long: " <> String.duplicate("a", 5000)]) == 431
    end

    test "number of headers" do
      headers = fn n -> for i <- 1..n, do: "X-#{i}: a" end

      assert status("/exauth/x", headers.(90)) == 200
      assert status("/exauth/x", headers.(110)) == 431
    end

    test "requests that never reach the router" do
      for {request, status} <- [
            {"GET /is_alive HTTP/1.1\r\n\r\n", 400},
            {"GET /is_alive HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", 400},
            {"GET /is_alive HTTP/2.0\r\nHost: a\r\n\r\n", 505},
            {"GET /is_alive HTTP/1.1\r\nHost : a\r\n\r\n", 400},
            {"GET /is_alive HTTP/1.1\r\nHost: a\r\nno colon\r\n\r\n", 400},
            {"nonsense\r\n\r\n", 400}
          ] do
        assert {request, status} == {request, request |> send_raw() |> status_of()}
      end
    end

    test "HTTP/1.0" do
      assert "GET /is_alive HTTP/1.0\r\nHost: a\r\n\r\n" |> send_raw() |> status_of() == 200
    end

    test "a broken percent code in the path is text like any other" do
      assert status("/exauth/%zz", []) == 200
      assert status("/exauth/api/%zz", []) == 401
    end

    test "two requests on one connection" do
      request = "GET /is_alive HTTP/1.1\r\nHost: a\r\n\r\n"
      last = "GET /is_alive HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n"

      assert (request <> last) |> send_raw() |> String.split("HTTP/1.1 200 OK") |> length() == 3
    end
  end

  defp expected({:org, name, rest}),
    do: [{"x-semaphore-org-id", "id-of-#{name}"}, {"x-semaphore-org-username", name}] ++ rest

  defp expected(:login), do: [{"location", "https://id.semaphoretest.test"}]

  defp expected({:login_from, host, path, rest}) do
    from = URI.encode_www_form("http://#{host}.#{@domain}#{path}")
    [{"location", "https://id.semaphoretest.test?redirect_to=#{from}"}] ++ rest
  end

  defp expected({:sso, org, path}) do
    from = URI.encode_www_form("http://#{org}.#{@domain}#{path}")
    query = "org_id=id-of-#{org}&redirect_to=#{from}"

    [{"location", "https://id.semaphoretest.test/login?#{query}"}] ++
      expected({:org, org, [@delete_cookie]})
  end

  defp expected(headers), do: headers

  defp answer(host, path, headers, options \\ []) do
    [head | _body] = host |> raw(path, headers, options) |> String.split("\r\n\r\n", parts: 2)
    ["HTTP/1.1 " <> status | headers] = String.split(head, "\r\n")
    headers = Enum.map(headers, &(&1 |> String.split(": ", parts: 2) |> List.to_tuple()))

    # in alphabetical order, cookies at the end
    names = Enum.map(headers, &elem(&1, 0))
    assert names == Enum.sort_by(names, &{&1 == "set-cookie", &1})
    common = ["cache-control", "connection", "content-length", "date", "server"]
    assert common -- names == []

    {status |> String.slice(0, 3) |> String.to_integer(),
     Enum.reject(headers, fn {name, _} -> name in common end)}
  end

  defp status(path, headers), do: "rt" |> raw(path, headers) |> status_of()

  defp status_of("HTTP/1.1 " <> <<status::binary-size(3), _::binary>>),
    do: String.to_integer(status)

  defp raw(host, path, headers, options \\ []) do
    host = if host, do: ["Host: #{host}.#{@domain}"], else: []
    ip = Keyword.get(options, :ip, @client)
    ip = if ip, do: ["X-Forwarded-For: #{ip}"], else: []

    ["#{options[:method] || "GET"} #{path} HTTP/1.1"]
    |> Enum.concat(host ++ ip ++ headers ++ ["Connection: close", "", ""])
    |> lines()
    |> send_raw()
  end

  defp send_raw(request) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", 4000, [:binary, active: false])
    :ok = :gen_tcp.send(socket, request)
    answer = receive_all(socket, "")
    :gen_tcp.close(socket)
    String.replace(answer, ~r/date: [^\r]*/, "date: X")
  end

  defp receive_all(socket, received) do
    case :gen_tcp.recv(socket, 0, 2_000) do
      {:ok, data} -> receive_all(socket, received <> data)
      {:error, _} -> received
    end
  end

  defp lines(lines), do: Enum.join(lines, "\r\n")
end
