defmodule Guard.AcceptedTextsTest do
  @moduledoc """
  Which emails, names and addresses are accepted, and in which form they are stored. Many come
  from other systems, so a stricter rule would keep people out, and a looser one is a hole.
  """

  use Guard.RepoCase, async: true

  alias Guard.FrontRepo.{Organization, OrganizationContact, User}
  alias Guard.Invitees.LoginSegment
  alias Guard.McpOAuth.{Authorize, Consent, Register}
  alias Guard.Store.CliAuthCode

  @emails [
    {"a@b.co", true},
    {"A.b+c-d_e%f@x-y.z.ORG", true},
    {"a@b_c.co", true},
    {"a@b.c_d", true},
    {"a@-b.co", true},
    {"a@1.2.3.44", true},
    {"forêt@example.com", true},
    {"ú@example.com", true},
    {"a@forêt.fr", true},
    {"jörg@example.com", false},
    {"josé@example.com", false},
    {"a@münchen.de", false},
    {"иван@example.com", false},
    {"日本@example.com", false},
    {"a@b", false},
    {"a@b.c", false},
    {"@b.co", false},
    {"a@.co", false},
    {"a@b..co", false},
    {"a@b@c.co", false},
    {"a b@c.co", false},
    {" a@b.co", false},
    {"a@b.co ", false},
    {"a@b.co\n\n", false},
    {"a@b.co\r\n", false},
    {"a\n@b.co", false},
    {"a'b@c.co", false},
    {"\"a\"@b.co", false},
    {"", false}
  ]

  describe "emails of users" do
    test "with letters, digits and signs" do
      for {email, valid?} <- @emails do
        assert {email, valid_email?(email)} == {email, valid?}
      end
    end

    test "that are long" do
      assert valid_email?(String.duplicate("a.", 3_000) <> "@example.com")
      assert valid_email?("a@b.co" <> String.duplicate("m", 5_000))
      refute valid_email?(String.duplicate("a", 20_000))
    end

    # The pattern reads bytes. A letter outside of ASCII passes when each of its bytes does.
    test "with every byte from the space on, and every letter of two bytes" do
      letters = Enum.concat([[0xAA, 0xB5, 0xBA], 0xC0..0xD6, 0xD8..0xF6, 0xF8..0xFF])
      word = Enum.concat([?0..?9, ?A..?Z, [?_], ?a..?z, letters])

      accepted = fn before, rest ->
        Enum.filter(32..255, &valid_email?(before <> <<&1>> <> rest))
      end

      assert accepted.("a", "b@example.com") == Enum.sort(~c"%+-." ++ word)
      assert accepted.("a@ex", "ample.com") == Enum.sort(~c"-." ++ word)
      assert accepted.("a@example.co", "m") == word
      assert accepted.("a@example.com", "") == word

      two_bytes = Enum.count(0x80..0x7FF, &valid_email?("a" <> <<&1::utf8>> <> "@example.com"))
      assert two_bytes == 87
    end

    test "of service accounts" do
      email = &User.generate_service_account_email/2
      assert email.("My Žar  App!", "zar-org") == "my-ar-app@service-accounts.zar-org.localhost"
      assert email.("--a--b--", "İstanbul") == "a-b@service-accounts.i-stanbul.localhost"

      for {email, valid?} <- [
            {"a.b-c@service-accounts.org.localhost", true},
            {"a@service-accounts.org.LOCALHOST", true},
            {"a@service-accounts.localhost", false},
            {"a@service-accounts.org.example.com", false},
            {"a@org.localhost", false}
          ] do
        params = %{
          email: email,
          name: "n",
          creation_source: :service_account,
          org_id: Ecto.UUID.generate()
        }

        changeset = User.service_account_changeset(%User{}, params)
        assert {email, changeset.valid?} == {email, valid?}
      end
    end
  end

  test "blank text of a user is stored as nothing, and spaces around a text are kept" do
    for {given, stored} <- [{"", nil}, {"  ", nil}, {" a ", " a "}, {"\t", nil}] do
      changeset = User.changeset(%User{company: "x"}, %{company: given})
      assert {given, changeset.changes} == {given, %{company: stored}}
    end

    assert %{errors: [name: _]} = User.changeset(%User{email: "a@b.co"}, %{name: "  "})
    assert %{errors: [name: _]} = change_user(%{name: String.duplicate("ž", 256)})
    assert %{valid?: true} = change_user(%{name: String.duplicate("ž", 255)})
  end

  describe "organizations" do
    test "usernames" do
      message =
        "Use min. 3 characters, only lowercase letters a-z, numbers 0-9 and dash, no spaces."

      for {username, expected} <- [
            {"abc", nil},
            {"a-1", nil},
            {"a--", nil},
            {"123", nil},
            {String.duplicate("a", 62), nil},
            {String.duplicate("a", 63), "Too long"},
            {"ab", message},
            {"-abc", message},
            {"Abc", message},
            {"a_c", message},
            {"a.c", message},
            {"abc\n", message},
            {"žar", message},
            {" abc", message},
            {"", "Cannot be empty"},
            {"  ", message},
            {"domain1", "Already taken"}
          ] do
        errors = organization_errors(%{username: username})
        assert {username, List.first(errors[:username] || [])} == {username, expected}
      end
    end

    # A blank text is kept, because it switches a restriction off.
    test "blank text is stored as it is" do
      organization = %Organization{ip_allow_list: "1.2.3.4", allowed_id_providers: "okta"}
      params = %{ip_allow_list: "", allowed_id_providers: " ", settings: %{}}
      changeset = Organization.changeset(organization, params)
      assert organization_errors(%{name: "  "}) == %{}
      assert organization_errors(%{name: ""}) == %{name: ["Cannot be empty"]}
      assert changeset.changes == %{ip_allow_list: "", allowed_id_providers: " ", settings: %{}}
    end

    test "lists of addresses" do
      for {list, valid?} <- [
            {"1.2.3.4", true},
            {"1.2.3.4, 10.0.0.0/8 ,::1", true},
            {"10.0.0.0/0,10.0.0.0/32", true},
            {"2001:db8::1", true},
            {"2001:db8::/32", true},
            {"10.1/16", true},
            {",,", true},
            {"1.2.3", false},
            {"1.2.3.256", false},
            {"1.2.3.4/33", false},
            {"2001:db8::/64", false},
            {"1.2.3.4/a", false},
            {"1.2.3.4/8/8", false},
            {"1.2.3.4-1.2.3.9", false},
            {"example.com", false}
          ] do
        errors = organization_errors(%{ip_allow_list: list})
        assert {list, errors[:ip_allow_list] == nil} == {list, valid?}
      end
    end

    test "emails of contacts" do
      for {email, valid?} <- [{"a@b", true}, {"ž@ž", true}, {"a b@c", false}, {"a@", false}] do
        params = %{email: email, contact_type: :MAIN, organization_id: Ecto.UUID.generate()}
        changeset = OrganizationContact.changeset(%OrganizationContact{}, params)
        assert {email, Keyword.has_key?(changeset.errors, :email)} == {email, not valid?}
      end
    end
  end

  test "logins that may go into an address" do
    for login <- ["a", "a.b-c_D9", "...", "-"] do
      assert LoginSegment.validate(login) == {:ok, login}
    end

    for login <- ["", ".", "..", "a\n", "a\r\nb", "a b", "a/b", "a%2f", "a&b", "ž", "a?b", nil] do
      assert {login, LoginSegment.validate(login)} == {login, {:error, :invalid_login_segment}}
    end
  end

  test "the git provider of a repository" do
    for {url, provider} <- [
          {"git@github.com:a/b.git", "github"},
          {"https://bitbucket.org/a/b", "bitbucket"},
          {"ssh://git@gitlab.com:22/a/b.git", "gitlab"},
          {"https://example.com/a/b", "github"},
          {"nothing", "github"}
        ] do
      assert {url, Guard.RepoUrl.map_provider(url)} == {url, provider}
    end
  end

  describe "apps that ask for access" do
    test "addresses that an app may register" do
      for {address, valid?} <- [
            {"https://example.com/cb", true},
            {"https://example.com:8443/cb?a=b", true},
            {"https://[::1]/cb", true},
            {"http://localhost:1234/cb", true},
            {"http://127.0.0.1/", true},
            {"HTTPS://example.com/", true},
            {"http://example.com/", false},
            {"http://[::1]/cb", false},
            {"https://a@example.com/", false},
            {"https://@example.com/", true},
            {"https:///cb", false},
            {"https:example.com", false},
            {"https://exa mple.com/", false},
            {"https://example.com/\n", false},
            {"https://exämple.com/", false},
            {"cursor://cb", false},
            {"javascript:alert(1)", false},
            {"", false},
            {1, false}
          ] do
        result = Register.register(%{"redirect_uris" => [address]})
        assert {address, match?({:ok, _}, result)} == {address, valid?}
      end

      assert {:ok, %{"client_name" => " a ", "redirect_uris" => ["http://localhost/a"]}} =
               Register.register(%{
                 "client_name" => " a ",
                 "redirect_uris" => ["http://localhost/a"]
               })
    end

    test "a blank name is stored as nothing, and spaces around a name are kept" do
      for {name, stored} <- [{"", nil}, {"  ", nil}, {" a ", " a "}, {nil, nil}] do
        metadata = %{"redirect_uris" => ["https://a.example"], "client_name" => name}
        assert {:ok, %{"client_name" => answered}} = Guard.McpOAuth.Register.register(metadata)
        assert {name, answered} == {name, stored}
      end
    end

    test "names as a user sees them" do
      for {name, shown} <- [
            {" Žar  App ", "Žar  App"},
            {"a\u202Eb\u200Bc\u00ADd", "abcd"},
            {"\u3164\u2800\u115F", "id"},
            {"a\nb\0", "ab"},
            {"👩‍👩‍👧", "👩👩👧"},
            {"\u00A0a\u00A0", "a"},
            {<<255>>, "id"},
            {"", "id"},
            {nil, "id"},
            {String.duplicate("ž", 60), String.duplicate("ž", 60)},
            {String.duplicate("ž", 61), String.duplicate("ž", 59) <> "…"}
          ] do
        assert {name, Consent.display_name(name, "id")} == {name, shown}
      end
    end

    test "the place that gets the access as a user sees it" do
      for {address, shown} <- [
            {"https://example.com/cb", {"example.com", :remote}},
            {"https://EXAMPLE.com:8443/cb", {"EXAMPLE.com:8443", :remote}},
            {"http://localhost:80/", {"localhost", :local}},
            {"http://127.0.0.1:99/", {"127.0.0.1:99", :local}},
            {"http://[::1]:99/", {"[::1]:99", :local}},
            {"https://a.example@b.example/", {"b.example", :unusual}},
            {"https://exämple.com/", {"ex%C3%A4mple.com", :unusual}},
            {"https://a.example\\@b.example/", {"unknown", :unusual}},
            {"https://a.example/ b", {"unknown", :unusual}},
            {"https:///", {"unknown", :unusual}},
            {"cursor://a/b", {"cursor:", :app}},
            {"com.example.app:/cb", {"com.example.app:", :app}},
            {"no scheme", {"unknown", :unusual}},
            {nil, {"unknown", :unusual}}
          ] do
        assert {address, Consent.redirect_destination(address)} == {address, shown}
      end
    end

    test "the address that a user is sent back to" do
      assert Authorize.build_success_redirect("http://localhost:1/cb?a=b+c&z", "c/+=", "s t") ==
               "http://localhost:1/cb?a=b+c&code=c%2F%2B%3D&state=s+t&z="

      assert Authorize.build_success_redirect("cursor://a/b#c", "1") == "cursor://a/b?code=1#c"

      assert Authorize.build_error_redirect("https://a.example", "e", "it's no", nil) ==
               "https://a.example?error=e&error_description=it%27s+no"
    end
  end

  test "codes that a user types" do
    for {typed, code} <- [
          {"bcdf-ghjk", "BCDFGHJK"},
          {" BCDF GHJK\n", "BCDFGHJK"},
          {"bçdf", "BDF"},
          {"", ""},
          {nil, ""}
        ] do
      assert {typed, CliAuthCode.normalize_user_code(typed)} == {typed, code}
    end
  end

  defp valid_email?(email), do: change_user(%{email: email}).valid?

  defp change_user(params),
    do: User.changeset(%User{}, Map.merge(%{email: "a@b.co", name: "n"}, params))

  defp organization_errors(params) do
    params = Map.merge(%{name: "n", username: "abc", creator_id: Ecto.UUID.generate()}, params)

    %Organization{}
    |> Organization.changeset(params)
    |> Ecto.Changeset.traverse_errors(fn {message, _options} -> message end)
  end
end
