defmodule Guard.GrpcServers.WireFormatTest do
  @moduledoc """
  The answers of this service as bytes, because other services were built with other versions of
  the libraries: numbers of the fields and of the enums, statuses, and the texts of errors.
  """

  use Guard.RepoCase, async: false

  import Support.Wire, only: [int: 2, message: 2, string: 2]

  alias Support.Wire

  @auth "InternalApi.Auth.Authentication/"
  @config "InternalApi.InstanceConfig.InstanceConfigService/"
  @guard "InternalApi.Guard.Guard/"
  @organizations "InternalApi.Organization.OrganizationService/"
  @users "InternalApi.User.UserService/"
  @nobody "00000000-0000-4000-8000-000000000001"
  @unknown_value 77

  setup do
    Support.Guard.Store.clear!()

    {:ok, user} =
      Support.Members.insert_user(
        name: "Žar Čović",
        email: "zar@example.com",
        salt: "pepper",
        company: "Co",
        creation_source: :okta,
        authentication_token: Guard.AuthenticationToken.hash_token("token")
      )

    {:ok, _} =
      Support.Members.insert_repo_host_account(
        login: "zar",
        github_uid: "1",
        user_id: user.id,
        repo_host: "bitbucket",
        permission_scope: "repo",
        token: "t"
      )

    {:ok, user: user}
  end

  describe "a sign-in" do
    test "with an API token", %{user: user} do
      assert answer(@auth <> "Authenticate", string(1, "token")) == [
               {1, 1},
               {3, "Žar Čović"},
               {4, user.id},
               {5, 1}
             ]
    end

    test "with a cookie", %{user: user} do
      for {provider, number} <- [
            {"GITHUB", 2},
            {"BITBUCKET", 3},
            {"GITLAB", 4},
            {"OKTA", 5},
            {"other", nil}
          ] do
        cookie = cookie(user, %{"id_provider" => provider, "expires_at" => 4_070_908_800})
        answer = answer(@auth <> "AuthenticateWithCookie", string(1, cookie))
        id_provider = if number, do: [{5, number}], else: []

        assert {provider, answer} ==
                 {provider,
                  [{1, 1}, {3, "Žar Čović"}, {4, user.id}] ++
                    id_provider ++ [{6, "127.0.0.1"}, {7, "Mozilla (Žar)"}]}
      end
    end

    test "that is refused", %{user: user} do
      expired = &cookie(user, %{"id_provider" => &1, "expires_at" => 1_704_448_800})

      for {method, value, expected} <- [
            {"Authenticate", "", []},
            {"Authenticate", "other", []},
            {"AuthenticateWithCookie", "", []},
            {"AuthenticateWithCookie", "garbage", []},
            {"AuthenticateWithCookie", cookie(%{user | salt: "salt"}, %{}), []},
            {"AuthenticateWithCookie", expired.("OKTA"), [{8, "SESSION_EXPIRED_OKTA"}]},
            {"AuthenticateWithCookie", expired.("GITHUB"), [{8, "SESSION_EXPIRED"}]}
          ] do
        assert {value, answer(@auth <> method, string(1, value))} == {value, expected}
      end
    end
  end

  describe "a user" do
    test "is described with numbers for its git provider and origin", %{user: user} do
      body = Wire.call(@users <> "Describe", string(2, user.id)).body
      assert Wire.value(body, 3) == "zar@example.com"
      assert Wire.value(body, 10) == "Žar Čović"
      assert provider = Wire.value(body, 16)
      assert Wire.fields(provider) == [{1, 1}, {2, 3}, {3, "zar"}, {4, "1"}]

      described = Wire.value(body, 17)
      assert Wire.value(described, 1) == user.id
      assert Wire.value(described, 8) == "Co"
      assert Wire.value(described, 12) == provider
      assert Wire.value(described, 16) == 1
    end

    test "is found by the git provider", %{user: user} do
      by_provider = fn type, uid ->
        method = @users <> "DescribeByRepositoryProvider"
        Wire.call(method, message(1, [int(1, type), string(4, uid)]))
      end

      assert Wire.value(by_provider.(1, "1").body, 1) == user.id

      for {type, uid} <- [{0, "1"}, {2, "1"}, {1, "2"}] do
        assert %{status: "5", message: "User not found."} = by_provider.(type, uid)
      end

      # A number that nobody knows isn't one of the providers.
      assert by_provider.(@unknown_value, "1").status != "0"
    end

    test "gets a favorite of the given kind", %{user: user} do
      favorite = string(1, user.id) <> string(2, @nobody) <> string(3, @nobody)

      for {number, kind} <- [{0, "PROJECT"}, {1, "DASHBOARD"}] do
        request = if number == 0, do: favorite, else: favorite <> int(4, number)
        assert Wire.call(@users <> "CreateFavorite", request).body == request

        assert Guard.FrontRepo.get_by(Guard.FrontRepo.Favorite, kind: kind)
        assert Wire.call(@users <> "DeleteFavorite", request).body == request
        refute Guard.FrontRepo.get_by(Guard.FrontRepo.Favorite, kind: kind)
      end
    end
  end

  # Other services compare some of these texts, letter by letter.
  test "errors keep their status and text", %{user: user} do
    organization = string(2, "Žar") <> string(3, "Ab") <> string(1, @nobody)

    for {method, request, status, text} <- [
          {@users <> "Describe", string(2, @nobody), 5, "User with id #{@nobody} not found"},
          {@users <> "DescribeByEmail", string(1, "ž"), 5, "User not found."},
          {@users <> "GetRepositoryToken", string(1, user.id) <> int(2, 1), 3,
           "Integration Type: 'GITHUB_APP' is not supported."},
          {@users <> "GetRepositoryToken", string(1, @nobody), 5, "User not found."},
          {@users <> "GetRepositoryToken", string(1, user.id), 5,
           "Integration 'GITHUB_OAUTH_TOKEN' not found."},
          {@users <> "GetRepositoryToken", string(1, user.id) <> int(2, 4), 5,
           "Integration 'GIT' not found."},
          {@users <> "DeleteWithOwnedOrgs", string(1, "a"), 3,
           "Invalid uuid passed as an argument where uuid v4 was expected."},
          {@users <> "RegenerateToken", string(1, @nobody), 5, "User '#{@nobody}' not found"},
          {@users <> "Update", "", 3, "Invalid user."},
          {@guard <> "Refresh", "", 12,
           "This service has been deprecated and is no longer supported. " <>
             "Use RBAC RefreshCollaborators instead."},
          {@organizations <> "Create", organization, 3,
           ~s({"username":["Use min. 3 characters, only lowercase letters a-z, numbers 0-9 ) <>
             ~s(and dash, no spaces."]})},
          {@config <> "ListConfigs", "", 3, "You must specify at least one configuration type"},
          {@config <> "ListConfigs", int(1, 0), 3,
           "Can not list configuration for type CONFIG_TYPE_UNSPECIFIED"},
          {@config <> "ModifyConfig", message(1, int(1, 4) <> int(3, 1)), 5,
           "Configuration not found for type :CONFIG_TYPE_GITLAB_APP"}
        ] do
      answer = Wire.call(method, request)
      assert {method, answer.status, answer.message} == {method, "#{status}", text}
      assert answer.body == nil
    end
  end

  # Without a status, the HTTP status 404 tells the caller
  test "a method or a service that doesn't exist is not answered" do
    for method <- [@users <> "Nothing", "InternalApi.Nothing/Describe"] do
      assert %{status: status, body: nil} = Wire.call(method, "")
      assert status in ["2", "12", nil]
    end
  end

  test "an exception is an unknown error, without its text" do
    request = string(1, "not a uuid") <> string(2, "not a uuid")

    assert Wire.call(@guard <> "ResetPassword", request) ==
             %{status: "2", body: nil, message: "Internal Server Error"}
  end

  test "the validation of an organization has the messages of all fields" do
    organization = &[string(1, &1), string(5, &2), string(6, @nobody)]
    validate = &Wire.call(@organizations <> "IsValid", organization.(&1, &2)).body
    assert validate.("free-name", "Žar") == int(1, 1)

    body = validate.("testing", String.duplicate("ž", 63))
    assert Wire.value(body, 1) == nil

    assert body |> Wire.value(2) |> Jason.decode!() == %{
             "name" => ["Too long"],
             "username" => ["Already taken"]
           }
  end

  describe "settings of a git provider" do
    test "tell what to set up, in a fixed order" do
      body = Wire.call(@config <> "ListConfigs", int(1, 1) <> int(1, 3) <> int(1, 4)).body
      configs = Wire.values(body, 1)

      assert Enum.map(configs, &{Wire.value(&1, 1), Wire.value(&1, 3)}) == [
               {1, 1},
               {3, 1},
               {4, 1}
             ]

      [github, bitbucket, gitlab] =
        for config <- configs do
          for field <- Wire.values(config, 4), do: {Wire.value(field, 1), Wire.value(field, 2)}
        end

      assert github == [
               {"callback_urls",
                "https://id.localhost/auth/github/callback," <>
                  "https://id.localhost/oauth/github/callback"},
               {"permissions",
                "administration:write,checks:write,contents:write,emails:read,issues:read," <>
                  "members:read,metadata:read,organization_hooks:write,pull_requests:read," <>
                  "repository_hooks:write,statuses:write"},
               {"webhook_url", "https://hooks.localhost/github"},
               {"setup_url", "https://me.localhost/github_app_installation"},
               {"url", "https://id.localhost"}
             ]

      assert [{"redirect_urls", _}, {"permissions", permissions}] = bitbucket

      assert permissions ==
               "Accounts:read,Issues:read,Projects:read,Pull requests:write," <>
                 "Repositories:admin,Webhooks:read and write,Workspace membership:read"

      assert [{"redirect_urls", _}, {"permissions", _}] = gitlab
    end

    test "are read in a fixed order" do
      fields =
        for key <- ["client_secret", "client_id"],
            do: message(2, [string(1, key), string(2, "ž")])

      assert %{status: "0", body: ""} =
               Wire.call(@config <> "ModifyConfig", message(1, [int(1, 3), fields, int(3, 2)]))

      [config] = Wire.call(@config <> "ListConfigs", int(1, 3)).body |> Wire.values(1)
      assert Wire.value(config, 3) == 2

      assert config |> Wire.values(2) |> Enum.map(&Wire.fields/1) == [
               [{1, "client_id"}, {2, "ž"}],
               [{1, "client_secret"}, {2, "ž"}]
             ]
    end
  end

  defp answer(method, request) do
    answer = Wire.call(method, request)
    assert answer.status == "0"
    Wire.fields(answer.body)
  end

  defp cookie(user, values) do
    %{
      "warden.user.user.key" => [[user.id], user.salt],
      "ip_address" => "127.0.0.1",
      "user_agent" => "Mozilla (Žar)"
    }
    |> Map.merge(values)
    |> Guard.Session.encrypt_cookie()
  end
end
