defmodule Guard.Id.Api.Test do
  import Tesla.Mock
  import ExUnit.CaptureLog

  use Guard.RepoCase, async: false
  doctest Guard.Id.Api, import: true

  import Support.ApiTestHelpers

  setup do
    FunRegistry.clear!()
    Guard.FakeServers.setup_responses_for_development()

    Support.Guard.Store.clear!()
    Guard.FrontRepo.delete_all(Guard.FrontRepo.User)

    :ok
  end

  describe "Health Checks" do
    test "Pod Health Check" do
      {:ok, response} = send_login_request(path: "/is_alive")
      assert response.status_code == 200
    end
  end

  describe "CLI token endpoints send Cache-Control: no-store" do
    setup do
      bypass = Guard.Mocks.OpenIDConnect.discovery_document_server()
      disc_url = "http://localhost:#{bypass.port}/.well-known/openid-configuration"

      oidc = Application.get_env(:guard, :oidc)

      Application.put_env(:guard, :oidc, %{
        discovery_url: disc_url,
        client_id: "test_client_id",
        client_secret: "test_client_secret"
      })

      on_exit(fn ->
        Application.put_env(:guard, :oidc, oidc)
      end)

      :ok
    end

    test "POST /cli/device rejects a urlencoded body nested past the limit" do
      {:ok, response} =
        HTTPoison.post(
          "http://localhost:4003/cli/device",
          nested_param(33),
          [{"content-type", "application/x-www-form-urlencoded"} | https_headers()]
        )

      assert response.status_code >= 400
    end

    test "POST /cli/device (success) is not cacheable" do
      {:ok, response} = send_post_request(path: "/cli/device", body: %{})

      assert response.status_code == 200
      assert cache_control(response) == "no-store"
    end

    test "POST /cli/token (error path) is not cacheable either" do
      {:ok, response} =
        send_post_request(path: "/cli/token", body: %{"grant_type" => "unsupported"})

      assert response.status_code == 400
      assert cache_control(response) == "no-store"
    end

    test "POST /cli/device returns the RFC 8628 fields with the 30-minute TTL" do
      {:ok, response} = send_post_request(path: "/cli/device", body: %{})

      assert response.status_code == 200
      body = Jason.decode!(response.body)

      assert is_binary(body["device_code"]) and body["device_code"] != ""
      assert body["user_code"] =~ ~r/^[A-Z]{4}-[A-Z]{4}$/
      assert body["verification_uri"] =~ "/device"
      assert body["verification_uri_complete"] =~ body["user_code"]
      assert body["expires_in"] == 1800
      assert body["interval"] == 5
    end

    test "POST /cli/token with the loopback grant type is no longer supported" do
      {:ok, response} =
        send_post_request(
          path: "/cli/token",
          body: %{"grant_type" => "authorization_code", "code" => "x"}
        )

      assert response.status_code == 400
      assert Jason.decode!(response.body) == %{"error" => "unsupported_grant_type"}
    end

    test "POST /cli/token with an unknown device_code is invalid_grant" do
      {:ok, response} =
        send_post_request(
          path: "/cli/token",
          body: %{
            "grant_type" => "urn:ietf:params:oauth:grant-type:device_code",
            "device_code" => "no-such-code"
          }
        )

      assert response.status_code == 400
      assert Jason.decode!(response.body) == %{"error" => "invalid_grant"}
    end

    test "GET /device renders the code entry page with the query prefill (authenticated)" do
      {:ok, response} =
        send_login_request(
          path: "/device",
          query: %{user_code: "BCDF-GHJK"},
          headers: [{"cookie", device_authed_cookie(prefill: "BCDF-GHJK")}]
        )

      assert response.status_code == 200
      assert response.body =~ "Enter the code shown in your terminal"
      assert response.body =~ "BCDF-GHJK"
    end
  end

  describe "GET /device with a parked device authorization" do
    setup do: start_oidc_bypass()

    test "no parked flow renders the entry form for an authenticated session" do
      {:ok, response} =
        send_login_request(path: "/device", headers: [{"cookie", device_authed_cookie([])}])

      assert response.status_code == 200
      assert response.body =~ "Enter the code shown in your terminal"
    end

    test "a parked pending flow resumes into the provider picker even when the session is authenticated" do
      {row, display} = pending_device_row()

      {:ok, response} =
        send_login_request(
          path: "/device",
          headers: [
            {"cookie", device_authed_cookie([]) <> "; " <> parked_state_cookie(row.id, display)}
          ]
        )

      # The device flow now lands on the new provider-picker login page instead
      # of a raw keycloak redirect; the authorization URL (with state) rides the
      # per-provider buttons.
      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "/protocol/openid-connect/auth"
      assert response.body =~ "kc_idp_hint=github"
    end

    test "a parked pending flow resumes the sign-in via the picker instead of re-asking for the code" do
      {row, display} = pending_device_row()

      {:ok, response} =
        send_login_request(
          path: "/device",
          headers: [{"cookie", parked_state_cookie(row.id, display)}]
        )

      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "kc_idp_hint=github"

      # A fresh state cookie is issued (carrying the device row ctx), exactly
      # like the code POST does, so the OIDC callback can still complete.
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
      assert cookie =~ "semaphore_auth_state="
    end

    test "the same ?user_code= as the parked flow also resumes into the picker" do
      {row, display} = pending_device_row()

      {:ok, response} =
        send_login_request(
          path: "/device",
          query: %{user_code: display},
          headers: [{"cookie", parked_state_cookie(row.id, display)}]
        )

      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "kc_idp_hint=github"
    end

    test "a parked pending flow renders the picker and completes through the OIDC callback to the consent page",
         %{bypass: bypass, client_id: client_id} do
      device_return_oidc_mock(bypass, client_id)
      {row, display} = pending_device_row()

      # GET /device resumes the parked flow: renders the picker (not a raw
      # keycloak redirect), re-parking the device row in a fresh state cookie.
      {:ok, r1} =
        send_login_request(
          path: "/device",
          headers: [{"cookie", parked_state_cookie(row.id, display)}]
        )

      assert r1.status_code == 200
      assert r1.body =~ "kc_idp_hint=github"
      {:ok, state} = extract_state_from_body(r1.body)
      {_, state_cookie} = Enum.find(r1.headers, fn h -> elem(h, 0) == "set-cookie" end)

      # Following a provider button drives the OIDC callback with the matching
      # state; the device row survives via the cookie and the grant reaches the
      # consent screen (mint - this account has no CLI token yet).
      {:ok, r2} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", state_cookie}],
          query: %{state: state}
        )

      assert r2.status_code == 200
      assert r2.body =~ "Authorize a command-line tool"
      assert r2.body =~ display
    end

    test "a ?user_code= for a DIFFERENT code wins over the parked flow" do
      {row, display} = pending_device_row()

      {:ok, response} =
        send_login_request(
          path: "/device",
          query: %{user_code: "WXYZ-WXYZ"},
          headers: [
            {"cookie",
             device_authed_cookie(prefill: "WXYZ-WXYZ") <>
               "; " <> parked_state_cookie(row.id, display)}
          ]
        )

      assert response.status_code == 200
      assert response.body =~ "Enter the code shown in your terminal"
      assert response.body =~ "WXYZ-WXYZ"
    end

    test "a parked flow whose row expired falls back to the form with a fresh-code hint" do
      {row, display} = pending_device_row()

      past = DateTime.utc_now() |> DateTime.add(-60, :second) |> DateTime.truncate(:second)
      {:ok, _} = Guard.Store.CliAuthCode.update_row(row, %{expires_at: past})

      {:ok, response} =
        send_login_request(
          path: "/device",
          headers: [
            {"cookie", device_authed_cookie([]) <> "; " <> parked_state_cookie(row.id, display)}
          ]
        )

      assert response.status_code == 200
      assert response.body =~ "That sign-in request expired"
      assert response.body =~ "Enter the code shown in your terminal"
    end

    test "a parked flow whose row was denied falls back to the plain form" do
      {row, display} = pending_device_row()
      {:ok, :denied} = Guard.CLIAuth.deny_device(row.id)

      {:ok, response} =
        send_login_request(
          path: "/device",
          headers: [
            {"cookie", device_authed_cookie([]) <> "; " <> parked_state_cookie(row.id, display)}
          ]
        )

      assert response.status_code == 200
      assert response.body =~ "Enter the code shown in your terminal"
      refute response.body =~ "That sign-in request expired"
    end

    test "a normal web-login OIDC state (2-tuple, no device ctx) renders the form" do
      secret = Application.get_env(:guard, :session_secret_key_base)

      cookie_conn =
        Plug.Test.conn(:get, "/")
        |> Map.put(:secret_key_base, secret)
        |> Guard.Utils.Http.put_state_value("semaphore_auth_state", {"oidc-state", "verifier"})

      cookie = "semaphore_auth_state=#{cookie_conn.resp_cookies["semaphore_auth_state"].value}"

      {:ok, response} =
        send_login_request(
          path: "/device",
          headers: [{"cookie", device_authed_cookie([]) <> "; " <> cookie}]
        )

      assert response.status_code == 200
      assert response.body =~ "Enter the code shown in your terminal"
    end
  end

  describe "GET /device is auth-first" do
    setup do: start_oidc_bypass()

    test "an anonymous GET with no marker renders the provider picker with a return-to-device state and no code in the button URLs" do
      {:ok, response} = send_login_request(path: "/device", query: %{user_code: "BCDF-GHJK"})

      # Anonymous device visitors now get the new provider-picker login page
      # rather than a raw keycloak redirect.
      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "/protocol/openid-connect/auth"
      assert response.body =~ "kc_idp_hint=github"
      # The prefill rides the encrypted state cookie, never the picker button URLs.
      refute response.body =~ "BCDF-GHJK"

      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
      assert cookie =~ "semaphore_auth_state="
    end

    test "with keycloak_login_page enabled the device flow still redirects straight to keycloak" do
      prev = Application.get_env(:guard, :keycloak_login_page)
      Application.put_env(:guard, :keycloak_login_page, true)
      on_exit(fn -> Application.put_env(:guard, :keycloak_login_page, prev) end)

      {:ok, response} = send_login_request(path: "/device", query: %{user_code: "BCDF-GHJK"})

      # The toggle preserves the old behavior: a raw keycloak redirect (no
      # provider picker, no kc_idp_hint), with the state cookie still parked so
      # the flow completes.
      assert response.status_code == 302
      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert location =~ "/protocol/openid-connect/auth"
      refute location =~ "kc_idp_hint"
      refute location =~ "BCDF-GHJK"

      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
      assert cookie =~ "semaphore_auth_state="
    end

    test "the device_return callback sets the marker cookie, redirects to a clean /device with the prefill, and starts NO standing session",
         %{bypass: bypass, client_id: client_id} do
      device_return_oidc_mock(bypass, client_id)

      # Anonymous visit with a prefill: lands on the provider picker, prefill
      # parked in the state cookie (never in the picker button URLs).
      {:ok, response} = send_login_request(path: "/device", query: %{user_code: "BCDF-GHJK"})

      assert response.status_code == 200
      refute response.body =~ "BCDF-GHJK"

      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
      {:ok, state} = extract_state_from_body(response.body)

      # Simulated IdP callback: instead of bouncing back to the edge-gated GET
      # /device (the old loop) or rendering in place (which would replay the
      # code on refresh), it 302s to a clean /device URL with the prefill and
      # sets the marker cookie - and does NOT open a standing app session.
      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302
      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert location == "https://id.#{domain()}/device?user_code=BCDF-GHJK"

      set_cookies =
        response.headers
        |> Enum.filter(fn h -> elem(h, 0) == "set-cookie" end)
        |> Enum.map(fn {_, c} -> c end)

      assert Enum.any?(set_cookies, &(&1 =~ "semaphore_cli_device_authed="))
      # device_return asserts "signed in" only; no full app session cookie.
      refute Enum.any?(set_cookies, &(&1 =~ "_sxtesting_session="))
    end

    test "device_return signs up a brand-new OIDC identity: creates the user, sets the marker, 302s to clean /device",
         %{bypass: bypass, client_id: client_id} do
      # A not-yet-existing OIDC identity, so find_or_create_user goes down the
      # create_with_oidc_data branch (the signup path the demo's Take 1 hits).
      email = "newbie@example.com"
      oidc_user_id = Ecto.UUID.generate()
      url = "#{Application.get_env(:guard, :oidc)[:manage_url]}/users/#{oidc_user_id}"

      Tesla.Mock.mock_global(fn
        %{method: :get, url: "https://bitbucket.org/api/2.0/users/5a6add182da8542a51d3fbcc"} ->
          json(%{"uuid" => "{babc48bc-fc2c-46f8-aae0-34c5ec255ffb}", "nickname" => "radwo"})

        %{method: :get, url: "https://api.github.com/user/184065"} ->
          json(%{"id" => 184_065, "login" => "radwo"})

        %{method: :get, url: ^url} ->
          json(%{
            "id" => oidc_user_id,
            "email" => email,
            "firstName" => "New",
            "lastName" => "Comer",
            "federatedIdentities" => [
              %{"identityProvider" => "github", "userId" => "184065", "userName" => "radwo"},
              %{
                "identityProvider" => "bitbucket",
                "userId" => "5a6add182da8542a51d3fbcc",
                "userName" => "radwo2"
              }
            ]
          })
      end)

      assert Guard.Store.RbacUser.fetch_by_oidc_id(oidc_user_id) == {:error, :not_found}

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user_id,
          name: "New Comer",
          email: email
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      # Real anonymous GET /device -> provider picker, prefill parked in the
      # state cookie.
      {:ok, r1} = send_login_request(path: "/device", query: %{user_code: "BCDF-GHJK"})
      assert r1.status_code == 200
      assert r1.body =~ "kc_idp_hint=github"
      {:ok, state} = extract_state_from_body(r1.body)
      {_, state_cookie} = Enum.find(r1.headers, fn h -> elem(h, 0) == "set-cookie" end)

      # device_return callback for the brand-new identity.
      {:ok, r2} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", state_cookie}],
          query: %{state: state}
        )

      assert r2.status_code == 302
      {_, location} = Enum.find(r2.headers, fn h -> elem(h, 0) == "location" end)
      assert location == "https://id.#{domain()}/device?user_code=BCDF-GHJK"
      assert set_cookie_pair(r2, "semaphore_cli_device_authed") != nil

      # The account was actually created via the create_with_oidc_data branch.
      assert {:ok, _user} = Guard.Store.RbacUser.fetch_by_oidc_id(oidc_user_id)
    end

    test "a failed device_return callback lands on a device-specific page, not /login" do
      # A device_return-shaped state cookie but a mismatching state param: the
      # exchange never happens; the user must not be dumped on bare /login.
      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          query: %{state: "does-not-match"},
          headers: [{"cookie", device_return_state_cookie("BCDF-GHJK")}]
        )

      assert response.status_code == 200
      assert response.body =~ "Sign-in failed"
      assert response.body =~ "Return to your terminal"
      refute response.body =~ "Log in to Semaphore"

      set_cookies =
        response.headers
        |> Enum.filter(fn h -> elem(h, 0) == "set-cookie" end)
        |> Enum.map(fn {_, c} -> c end)

      refute Enum.any?(set_cookies, &(&1 =~ "semaphore_cli_device_authed="))
    end

    test "the real anon GET -> callback -> fresh GET handoff composes without a loop",
         %{bypass: bypass, client_id: client_id} do
      device_return_oidc_mock(bypass, client_id)

      # 1. Real anonymous GET /device: provider picker, state cookie parked.
      {:ok, r1} = send_login_request(path: "/device", query: %{user_code: "BCDF-GHJK"})
      assert r1.status_code == 200
      assert r1.body =~ "kc_idp_hint=github"
      {:ok, state} = extract_state_from_body(r1.body)
      {_, state_cookie} = Enum.find(r1.headers, fn h -> elem(h, 0) == "set-cookie" end)

      # 2. Real device_return callback: 302 to /device, marker cookie set.
      {:ok, r2} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", state_cookie}],
          query: %{state: state}
        )

      assert r2.status_code == 302
      marker_cookie = set_cookie_pair(r2, "semaphore_cli_device_authed")
      assert marker_cookie != nil

      # 3. Fresh GET /device carrying ONLY the real marker cookie: renders the
      #    form, no redirect. This is the anti-loop guarantee, proven end to end.
      {:ok, r3} =
        send_login_request(
          path: "/device",
          query: %{user_code: "BCDF-GHJK"},
          headers: [{"cookie", marker_cookie}]
        )

      assert r3.status_code == 200
      assert r3.body =~ "Enter the code shown in your terminal"
      assert r3.body =~ "BCDF-GHJK"
      assert Enum.find(r3.headers, fn h -> elem(h, 0) == "location" end) == nil
    end

    test "an expired marker cookie with no edge header falls back to the provider picker" do
      stale = DateTime.utc_now() |> DateTime.add(-3600, :second) |> DateTime.to_unix()

      {:ok, response} =
        send_login_request(
          path: "/device",
          headers: [{"cookie", device_authed_cookie(issued_at: stale)}]
        )

      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "kc_idp_hint=github"
    end

    test "a different explicit ?user_code= ignores a stale marker and falls back to the provider picker" do
      {:ok, response} =
        send_login_request(
          path: "/device",
          query: %{user_code: "WXYZ-WXYZ"},
          headers: [{"cookie", device_authed_cookie(prefill: "BCDF-GHJK")}]
        )

      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "kc_idp_hint=github"
    end

    test "the same ?user_code= as the marker still renders the form" do
      {:ok, response} =
        send_login_request(
          path: "/device",
          query: %{user_code: "BCDF-GHJK"},
          headers: [{"cookie", device_authed_cookie(prefill: "BCDF-GHJK")}]
        )

      assert response.status_code == 200
      assert response.body =~ "Enter the code shown in your terminal"
      assert response.body =~ "BCDF-GHJK"
    end

    test "GET /device requires the device-auth marker cookie; a user-id header alone starts the OIDC sign-in" do
      # The auth-first flow authenticates from the marker cookie, not the request
      # user-id header, so with no marker it renders the OIDC provider picker.
      {:ok, response} = send_login_request(path: "/device", headers: [session_header()])

      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "kc_idp_hint=github"
      refute response.body =~ "Enter the code shown in your terminal"
    end

    test "GET /device with a blank user-id header and no marker starts the OIDC sign-in" do
      # A blank user-id header is normalized to no user, so the flow goes to OIDC.
      {:ok, response} =
        send_login_request(path: "/device", headers: [{"x-semaphore-user-id", ""}])

      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
      assert response.body =~ "kc_idp_hint=github"
      refute response.body =~ "Enter the code shown in your terminal"
    end
  end

  # Stands up an OIDC discovery mock and points the app's :oidc config at it,
  # restoring the previous config on exit. Shared by the "GET /device" describe
  # blocks that need a device-return-capable OIDC bypass.
  defp start_oidc_bypass do
    bypass = Guard.Mocks.OpenIDConnect.discovery_document_server()
    disc_url = "http://localhost:#{bypass.port}/.well-known/openid-configuration"

    oidc = Application.get_env(:guard, :oidc)

    Application.put_env(:guard, :oidc, %{
      discovery_url: disc_url,
      client_id: "test_client_id",
      client_secret: "test_client_secret"
    })

    on_exit(fn ->
      Application.put_env(:guard, :oidc, oidc)
    end)

    %{bypass: bypass, client_id: "test_client_id"}
  end

  # An x-semaphore-user-id request header with a random id. In the /device
  # auth-first flow the marker cookie, not this header, is the authentication
  # signal; used by the tests that assert the header alone does not authenticate.
  # The marker-cookie signal is device_authed_cookie/1.
  defp session_header, do: {"x-semaphore-user-id", Ecto.UUID.generate()}

  # Builds the encrypted device-auth marker cookie exactly as the device_return
  # callback sets it, using the same helper and secret as the app.
  defp device_authed_cookie(opts) do
    marker = %{
      device_authed: true,
      user_code_prefill: Keyword.get(opts, :prefill, ""),
      issued_at: Keyword.get(opts, :issued_at, DateTime.utc_now() |> DateTime.to_unix())
    }

    fabricate_cookie("semaphore_cli_device_authed", marker)
  end

  # A device_return-shaped state cookie (3-tuple with the device_return ctx),
  # as start_device_return_oidc/2 parks before the IdP round trip.
  defp device_return_state_cookie(prefill) do
    fabricate_cookie(
      "semaphore_auth_state",
      {"oidc-state", "oidc-verifier", %{device_return: true, user_code_prefill: prefill}}
    )
  end

  # Encrypts `value` under `key` with the app secret and returns a "name=value"
  # Cookie header string.
  defp fabricate_cookie(key, value) do
    secret = Application.get_env(:guard, :session_secret_key_base)

    conn =
      Plug.Test.conn(:get, "/")
      |> Map.put(:secret_key_base, secret)
      |> Guard.Utils.Http.put_state_value(key, value)

    "#{key}=#{conn.resp_cookies[key].value}"
  end

  # Stands up the OIDC discovery/token mocks for a successful device_return
  # sign-in of an existing OIDC user.
  defp device_return_oidc_mock(bypass, client_id) do
    {:ok, user} = Support.Factories.RbacUser.insert()
    {:ok, oidc_user} = Support.Factories.OIDCUser.insert(user.id)
    # authentication_token: nil so the consent page takes the mint path
    # ("Authorize a command-line tool"), not rotate; insert_user defaults it non-nil.
    {:ok, _} =
      Support.Members.insert_user(
        id: user.id,
        email: user.email,
        name: user.name,
        authentication_token: nil
      )

    {token, _claims} =
      Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
        id: oidc_user.oidc_user_id,
        name: "Foo Bar",
        email: "foo@example.com"
      })

    Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
      "token_type" => "Bearer",
      "id_token" => token,
      "access_token" => "MY_ACCESS_TOKEN",
      "refresh_token" => "OTHER_REFRESH_TOKEN",
      "expires_in" => 300
    })
  end

  # The "name=value" pair for a named cookie out of a response's Set-Cookie
  # headers (attributes stripped), or nil if absent.
  defp set_cookie_pair(response, name) do
    response.headers
    |> Enum.filter(fn h -> elem(h, 0) == "set-cookie" end)
    |> Enum.map(fn {_, c} -> c end)
    |> Enum.find(fn c -> String.starts_with?(c, name <> "=") end)
    |> case do
      nil -> nil
      c -> c |> String.split(";") |> List.first()
    end
  end

  # Creates a pending device row (as POST /cli/device would) and returns it
  # with its display-formatted user code.
  defp pending_device_row do
    {:ok, %{user_code: display}} = Guard.CLIAuth.request_device_authorization()
    {:ok, row} = Guard.CLIAuth.verify_user_code(display, nil)
    {row, display}
  end

  # Builds the encrypted state cookie exactly as the code POST parks it, using
  # the same helper and secret as the app.
  defp parked_state_cookie(row_id, display) do
    secret = Application.get_env(:guard, :session_secret_key_base)

    conn =
      Plug.Test.conn(:get, "/")
      |> Map.put(:secret_key_base, secret)
      |> Guard.Utils.Http.put_state_value(
        "semaphore_auth_state",
        {"oidc-state", "oidc-verifier", %{device_row_id: row_id, user_code_display: display}}
      )

    "semaphore_auth_state=#{conn.resp_cookies["semaphore_auth_state"].value}"
  end

  describe "parse_expires_at/1" do
    test "returns nil for nil input" do
      assert Guard.Id.Api.parse_expires_at(nil) == nil
    end

    test "converts integer unix seconds to DateTime" do
      assert %DateTime{} = dt = Guard.Id.Api.parse_expires_at(1_700_000_000)
      assert DateTime.to_unix(dt) == 1_700_000_000
    end

    test "passes through DateTime unchanged" do
      now = DateTime.utc_now() |> DateTime.truncate(:second)
      assert Guard.Id.Api.parse_expires_at(now) == now
    end

    test "returns nil instead of raising on out-of-range integer" do
      assert Guard.Id.Api.parse_expires_at(999_999_999_999_999_999) == nil
    end

    test "returns nil for unexpected shapes" do
      assert Guard.Id.Api.parse_expires_at("2024-01-01T00:00:00Z") == nil
      assert Guard.Id.Api.parse_expires_at(1.5) == nil
    end
  end

  describe "/oauth/:provider" do
    test "404 for non existing provider" do
      {:ok, response} = send_login_request(path: "/oauth/foo")

      assert response.status_code == 404
    end

    test "301 to github for github provider" do
      {:ok, response} = send_login_request(path: "/oauth/github")

      assert response.status_code == 302

      assert response.body =~
               "https://github.com/login/oauth/authorize?client_id=github_client_id"
    end

    test "redirects github sign-in to Mockatoo when enabled" do
      github_config = Application.get_env(:ueberauth, Ueberauth.Strategy.Github.OAuth)

      Application.put_env(:ueberauth, Ueberauth.Strategy.Github.OAuth,
        client_id: "mockatoo",
        client_secret: "mockatoo-secret",
        site: "https://app.mockatoo.globalunderdog.com/github/api/v3",
        authorize_url: "https://app.mockatoo.globalunderdog.com/github/login/oauth/authorize",
        token_url: "https://app.mockatoo.globalunderdog.com/github/login/oauth/access_token"
      )

      on_exit(fn ->
        Application.put_env(:ueberauth, Ueberauth.Strategy.Github.OAuth, github_config)
      end)

      {:ok, response} = send_login_request(path: "/oauth/github")

      assert response.status_code == 302

      assert response.body =~
               "https://app.mockatoo.globalunderdog.com/github/login/oauth/authorize?client_id=mockatoo"
    end

    test "301 to bitbucket for bitbucket provider" do
      {:ok, response} = send_login_request(path: "/oauth/bitbucket")

      assert response.status_code == 302

      assert response.body =~
               "https://bitbucket.org/site/oauth2/authorize?client_id=bitbucket_client_id"
    end

    test "301 to gitlab for gitlab provider" do
      {:ok, response} = send_login_request(path: "/oauth/gitlab")

      assert response.status_code == 302

      assert response.body =~
               "https://gitlab.com/oauth/authorize?client_id=gitlab_client_id"
    end

    test "redirect_to query param present" do
      {:ok, response} =
        send_login_request(
          path: "/oauth/github",
          query: %{redirect_to: "https://#{domain()}/foo"}
        )

      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      assert response.status_code == 302

      assert response.body =~
               "https://github.com/login/oauth/authorize?client_id=github_client_id"

      assert cookie =~ "semaphore_redirect_to="
    end
  end

  describe "/oauth/:provider without ueberauth credentials" do
    setup do
      oauth_creds = Application.get_env(:ueberauth, Ueberauth.Strategy.Github.OAuth)
      Application.put_env(:ueberauth, Ueberauth.Strategy.Github.OAuth, [])
      Cachex.clear(:config_cache)

      on_exit(fn ->
        Application.put_env(:ueberauth, Ueberauth.Strategy.Github.OAuth, oauth_creds)
      end)

      :ok
    end

    test "400 when instance config is empty" do
      {:ok, response} = send_login_request(path: "/oauth/github")

      assert response.status_code == 500
    end

    test "302 when instance config can fetch" do
      setup_integration()
      {:ok, response} = send_login_request(path: "/oauth/github")

      assert response.status_code == 302

      assert response.body =~
               "https://github.com/login/oauth/authorize?client_id=github_app_client_id"

      cleanup_integration()
    end

    defp bitbucket_user_payload(uuid) do
      %{
        "uuid" => uuid,
        "nickname" => "kjhdda",
        "display_name" => "Foo Bar",
        "links" => %{
          "followers" => %{"href" => "https://bitbucket.org/kjhdda/followers"},
          "avatar" => %{"href" => "https://bitbucket.org/kjhdda/avatar"},
          "html" => %{"href" => "https://bitbucket.org/kjhdda"},
          "repositories" => %{"href" => "https://bitbucket.org/kjhdda/repos"}
        }
      }
    end

    defp run_bitbucket_oauth_round_trip(user_id) do
      run_oauth_round_trip(user_id, "bitbucket")
    end

    defp run_github_oauth_round_trip(user_id) do
      run_oauth_round_trip(user_id, "github")
    end

    defp run_oauth_round_trip(user_id, provider) do
      {:ok, response} =
        send_login_request(
          path: "/oauth/#{provider}",
          query: %{redirect_to: "https://me.#{domain()}/foo/bar"},
          headers: [{"x-semaphore-user-id", user_id}]
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)

      cookies =
        Enum.filter(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
        |> Enum.map(fn {_, cookie} -> {"cookie", cookie} end)

      schema = URI.parse(location)
      authorize_query = URI.decode_query(schema.query)

      {:ok, response} =
        send_login_request(
          path: "/oauth/#{provider}/callback",
          query: %{state: authorize_query["state"], code: "code"},
          headers:
            [
              {"x-semaphore-user-id", user_id}
            ]
            |> Enum.concat(cookies)
        )

      assert response.status_code == 302
      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      schema = URI.parse(location)
      URI.decode_query(schema.query)
    end

    defp setup_integration do
      Guard.Mocks.GithubAppApi.github_app_api()
      Application.put_env(:guard, :include_instance_config, true)

      private_key = JOSE.JWK.generate_key({:rsa, 1024})
      {_, pem_private_key} = JOSE.JWK.to_pem(private_key)

      Guard.InstanceConfig.Models.Config.changeset(%Guard.InstanceConfig.Models.Config{}, %{
        name: :CONFIG_TYPE_GITHUB_APP |> Atom.to_string(),
        config: %{
          app_id: "3213",
          slug: "slug",
          name: "name",
          client_id: "github_app_client_id",
          client_secret: "client_secret",
          pem: pem_private_key,
          html_url: "https://github.com",
          webhook_secret: "webhook_secret"
        }
      })
      |> Guard.InstanceConfig.Store.set()
    end

    defp cleanup_integration do
      Application.put_env(:guard, :include_instance_config, false)
      Guard.InstanceConfig.Store.delete(:CONFIG_TYPE_GITHUB_APP)
    end
  end

  describe "/oauth/:provider/callback" do
    setup do
      # Create a user thats already part of the organization, but does not have GH, Bitbucket, nor GitLab connected yet.
      # User's GH account is also already a collaborator on an existing project

      [user_id, org_id, project_id, gh_uid] = Enum.map(1..4, fn _ -> Ecto.UUID.generate() end)

      {:ok, _front_user} = Support.Factories.FrontUser.insert(id: user_id)
      {:ok, _rbac_user} = Support.Factories.RbacUser.insert(user_id)

      Support.Projects.insert(project_id: project_id, org_id: org_id)
      Support.Collaborators.insert(project_id: project_id, github_uid: gh_uid)

      %{
        user_id: user_id,
        org_id: org_id,
        project_id: project_id,
        gh_uid: gh_uid
      }
    end

    test "404 for non existing provider" do
      {:ok, response} = send_login_request(path: "/oauth/foo/callback")

      assert response.status_code == 404
    end

    test "400 for not authenticated user" do
      ["github", "bitbucket", "gitlab"]
      |> Enum.each(fn provider ->
        {:ok, response} = send_login_request(path: "/oauth/#{provider}/callback")

        assert response.status_code == 400
        assert response.body =~ "User is not authenticated"
      end)
    end

    test "error message when callback failed for github", %{user_id: user_id} do
      {:ok, response} =
        send_login_request(
          path: "/oauth/github/callback",
          headers: [{"x-semaphore-user-id", user_id}]
        )

      assert_callback_error_response(response)
    end

    test "error message when callback failed for bitbucket", %{user_id: user_id} do
      {:ok, response} =
        send_login_request(
          path: "/oauth/bitbucket/callback",
          headers: [{"x-semaphore-user-id", user_id}]
        )

      assert_callback_error_response(response)
    end

    test "error message when callback failed for gitlab", %{user_id: user_id} do
      {:ok, response} =
        send_login_request(
          path: "/oauth/gitlab/callback",
          headers: [{"x-semaphore-user-id", user_id}]
        )

      assert_callback_error_response(response)
    end

    test "success when callback pass for github", %{user_id: user_id, gh_uid: gh_uid} do
      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "name" => "Foo Bar", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([
            %{
              "email" => "kjhdda@example.com",
              "verified" => true,
              "primary" => true,
              "visibility" => "public"
            }
          ])
      end)

      {:ok, response} =
        send_login_request(
          path: "/oauth/github",
          query: %{redirect_to: "https://me.#{domain()}/foo/bar"},
          headers: [{"x-semaphore-user-id", user_id}]
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)

      cookies =
        Enum.filter(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
        |> Enum.map(fn {_, cookie} -> {"cookie", cookie} end)

      schema = URI.parse(location)
      query = URI.decode_query(schema.query)

      {:ok, response} =
        send_login_request(
          path: "/oauth/github/callback",
          query: %{state: query["state"], code: "code"},
          headers:
            [
              {"x-semaphore-user-id", user_id}
            ]
            |> Enum.concat(cookies)
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      schema = URI.parse(location)
      query = URI.decode_query(schema.query)

      assert response.status_code == 302
      assert schema.host == "me.#{domain()}"
      assert schema.path == "/foo/bar"
      assert query["status"] == "success"
    end

    test "callback for github surfaces invalid_uid code when provider omits user id", %{
      user_id: user_id
    } do
      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "name" => "Foo Bar"})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([
            %{
              "email" => "kjhdda@example.com",
              "verified" => true,
              "primary" => true,
              "visibility" => "public"
            }
          ])
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "error"
      assert query["code"] == "invalid_uid"
      assert query["provider"] == "github"
      refute Map.has_key?(query, "message")
    end

    test "callback for github surfaces account_taken when uid is connected to another user", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      {:ok, _} =
        Support.Members.insert_repo_host_account(
          github_uid: gh_uid,
          user_id: Ecto.UUID.generate(),
          login: "original-owner",
          name: "Original Owner",
          permission_scope: "user:email"
        )

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "name" => "Foo Bar", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "error"
      assert query["code"] == "account_taken"
      assert query["provider"] == "github"
      refute Map.has_key?(query, "message")

      assert {:error, :not_found} =
               Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "github")
    end

    test "callback for github claims the uid when the other user's link is revoked", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      stale_owner_id = Ecto.UUID.generate()

      {:ok, stale_rha} =
        Support.Members.insert_repo_host_account(
          github_uid: gh_uid,
          user_id: stale_owner_id,
          login: "previous-owner",
          name: "Previous Owner",
          permission_scope: "user:email",
          revoked: true
        )

      :ok = Support.Members.age_repo_host_account(stale_rha)

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "name" => "Foo Bar", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])

        # The previous owner's token is dead - that is what makes its row claimable.
        %{method: :get, url: "https://api.github.com" <> _} ->
          {:ok, %Tesla.Env{status: 401, body: %{}}}
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "success"

      {:ok, account} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "github")

      assert account.github_uid == gh_uid

      assert {:error, :not_found} =
               Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(
                 stale_owner_id,
                 "github"
               )
    end

    test "callback for github succeeds when reconnecting the user's own account", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      {:ok, _} =
        Support.Members.insert_repo_host_account(
          github_uid: gh_uid,
          user_id: user_id,
          login: "kjhdda",
          name: "Foo Bar",
          permission_scope: "user:email"
        )

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "name" => "Foo Bar", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "success"

      {:ok, account} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "github")

      assert account.github_uid == gh_uid
      assert account.token == "token"
    end

    test "callback for github keeps a revoked link revoked when the uid is actively held", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      # the caller's own link is revoked...
      {:ok, _} =
        Support.Members.insert_repo_host_account(
          github_uid: gh_uid,
          user_id: user_id,
          login: "kjhdda",
          name: "Foo Bar",
          permission_scope: "user:email",
          revoked: true
        )

      # ...while another user actively holds the same uid
      {:ok, _} =
        Support.Members.insert_repo_host_account(
          github_uid: gh_uid,
          user_id: Ecto.UUID.generate(),
          login: "current-holder",
          name: "Current Holder",
          permission_scope: "user:email"
        )

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "name" => "Foo Bar", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "error"
      assert query["code"] == "account_taken"
      assert query["provider"] == "github"

      {:ok, account} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "github")

      assert account.revoked == true
      assert account.token == nil
    end

    test "callback for github falls back to nickname when profile name is empty string", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "name" => "", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "success"

      {:ok, account} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "github")

      assert account.name == "kjhdda"
      assert account.login == "kjhdda"
    end

    test "callback for github falls back to nickname when profile omits name field", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "kjhdda", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "success"

      {:ok, account} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "github")

      assert account.name == "kjhdda"
    end

    test "callback for github surfaces missing_name code when both login and name are blank", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "", "name" => "", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])
      end)

      query = run_github_oauth_round_trip(user_id)

      assert query["status"] == "error"
      assert query["code"] == "missing_name"
      assert query["provider"] == "github"
      refute Map.has_key?(query, "message")
    end

    test "callback for github does not leak provider tokens into logs on failure", %{
      user_id: user_id,
      gh_uid: gh_uid
    } do
      secret_access_token = "ghs_super_secret_access_token_DO_NOT_LOG"
      secret_refresh_token = "ghr_super_secret_refresh_token_DO_NOT_LOG"

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://github.com/login/oauth/access_token"} ->
          json(%{
            "access_token" => secret_access_token,
            "refresh_token" => secret_refresh_token
          })

        %{method: :get, url: "https://api.github.com/user"} ->
          json(%{"login" => "", "name" => "", "id" => gh_uid})

        %{method: :get, url: "https://api.github.com/user/emails"} ->
          json([])
      end)

      log =
        capture_log([level: :info], fn ->
          query = run_github_oauth_round_trip(user_id)
          assert query["code"] == "missing_name"
        end)

      refute log =~ secret_access_token
      refute log =~ secret_refresh_token
      assert log =~ "code=missing_name"
      assert log =~ "provider=github"
      assert log =~ "kind=changeset:"
    end

    test "callback for bitbucket persists token_expires_at", %{user_id: user_id} do
      bitbucket_uuid = "{" <> Ecto.UUID.generate() <> "}"
      expires_in = 7200

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://bitbucket.org/site/oauth2/access_token"} ->
          json(%{
            "access_token" => "bitbucket-token",
            "refresh_token" => "bitbucket-refresh",
            "expires_in" => expires_in,
            "token_type" => "bearer",
            "scopes" => "account"
          })

        %{method: :get, url: "https://api.bitbucket.org/2.0/user"} ->
          json(bitbucket_user_payload(bitbucket_uuid))

        %{method: :get, url: "https://api.bitbucket.org/2.0/user/emails"} ->
          json(%{"values" => [%{"email" => "kjhdda@example.com", "is_primary" => true}]})
      end)

      lower_bound =
        DateTime.utc_now()
        |> DateTime.add(expires_in - 120, :second)
        |> DateTime.truncate(:second)

      query = run_bitbucket_oauth_round_trip(user_id)

      assert query["status"] == "success"

      {:ok, account} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "bitbucket")

      assert %DateTime{} = account.token_expires_at
      assert DateTime.compare(account.token_expires_at, lower_bound) in [:gt, :eq]
      assert account.token == "bitbucket-token"
      assert account.refresh_token == "bitbucket-refresh"
    end

    test "callback for bitbucket survives out-of-range expires_at without 500", %{
      user_id: user_id
    } do
      bitbucket_uuid = "{" <> Ecto.UUID.generate() <> "}"

      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://bitbucket.org/site/oauth2/access_token"} ->
          json(%{
            "access_token" => "bitbucket-token",
            "refresh_token" => "bitbucket-refresh",
            "expires_in" => 999_999_999_999_999,
            "token_type" => "bearer",
            "scopes" => "account"
          })

        %{method: :get, url: "https://api.bitbucket.org/2.0/user"} ->
          json(bitbucket_user_payload(bitbucket_uuid))

        %{method: :get, url: "https://api.bitbucket.org/2.0/user/emails"} ->
          json(%{"values" => []})
      end)

      query = run_bitbucket_oauth_round_trip(user_id)

      assert query["status"] == "success"

      {:ok, account} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user_id, "bitbucket")

      assert account.token_expires_at == nil
      assert account.token == "bitbucket-token"
      assert account.refresh_token == "bitbucket-refresh"
    end

    test "callback for gitlab surfaces invalid_uid code when provider omits user id", %{
      user_id: user_id
    } do
      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://gitlab.com/oauth/token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://gitlab.com/api/v4/user"} ->
          json(%{
            "username" => "kjhdda",
            "name" => "Foo Bar",
            "location" => "localhost?state=foo"
          })

        %{method: :get, url: "https://gitlab.com/oauth/authorize"} ->
          json(%{"access_token" => "token"})
      end)

      query = run_oauth_round_trip(user_id, "gitlab")

      assert query["status"] == "error"
      assert query["code"] == "invalid_uid"
      assert query["provider"] == "gitlab"
      refute Map.has_key?(query, "message")
    end

    test "success when callback pass for gitlab", %{user_id: user_id} do
      Tesla.Mock.mock_global(fn
        %{method: :post, url: "https://gitlab.com/oauth/token"} ->
          json(%{"access_token" => "token"})

        %{method: :get, url: "https://gitlab.com/api/v4/user"} ->
          json(%{
            "username" => "kjhdda",
            "name" => "Foo Bar",
            "id" => Ecto.UUID.generate(),
            "location" => "localhost?state=foo"
          })

        %{method: :get, url: "https://gitlab.com/oauth/authorize"} ->
          json(%{"access_token" => "token"})
      end)

      {:ok, response} =
        send_login_request(
          path: "/oauth/gitlab",
          query: %{redirect_to: "https://me.#{domain()}/foo/bar"},
          headers: [{"x-semaphore-user-id", user_id}]
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)

      cookies =
        Enum.filter(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
        |> Enum.map(fn {_, cookie} -> {"cookie", cookie} end)

      schema = URI.parse(location)
      query = URI.decode_query(schema.query)

      {:ok, response} =
        send_login_request(
          path: "/oauth/gitlab/callback",
          query: %{state: query["state"], code: "code"},
          headers:
            [
              {"x-semaphore-user-id", user_id}
            ]
            |> Enum.concat(cookies)
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      schema = URI.parse(location)
      query = URI.decode_query(schema.query)

      assert response.status_code == 302
      assert schema.host == "me.#{domain()}"
      assert schema.path == "/foo/bar"
      assert query["status"] == "success"
    end
  end

  describe "deeply nested parameters" do
    test "query string nested past the limit is rejected" do
      {:ok, response} =
        HTTPoison.get("http://localhost:4003/login?#{nested_param(33)}", https_headers())

      assert response.status_code >= 400
    end

    test "query string nested within the limit is accepted" do
      {:ok, response} =
        HTTPoison.get("http://localhost:4003/login?#{nested_param(32)}", https_headers())

      assert response.status_code == 200
    end
  end

  describe "/login" do
    test "no request parameters" do
      {:ok, response} = send_login_request()

      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
    end

    test "redirect_to query param present" do
      {:ok, response} = send_login_request(query: %{redirect_to: "https://#{domain()}"})
      assert response.status_code == 200

      {_, cookie} = List.keyfind(response.headers, "set-cookie", 0)

      assert cookie =~ "semaphore_redirect_to="
      assert cookie =~ "domain=.localhost"
      assert cookie =~ "path=/"
      assert cookie =~ "SameSite=None"
    end

    test "redirect_to query param present, redirects to valid domain only" do
      {:ok, response} =
        send_login_request(query: %{redirect_to: "https://#{domain()}example.com"})

      assert response.status_code == 200

      cookie = List.keyfind(response.headers, "set-cookie", 0)

      refute cookie
    end

    test "redirect_to query param present, redirects to valid domain only, checks host only" do
      {:ok, response} =
        send_login_request(query: %{redirect_to: "https://example.com?foo=#{domain()}"})

      assert response.status_code == 200

      cookie = List.keyfind(response.headers, "set-cookie", 0)

      refute cookie
    end

    test "org_id is present, but that org does not have Okta integration" do
      FunRegistry.set!(
        Support.Fake.OrganizationService,
        :describe,
        InternalApi.Organization.DescribeResponse.new(
          status: Support.Factories.status_ok(),
          organization: Support.Factories.organization()
        )
      )

      {:ok, response} = send_login_request(query: %{org_id: Ecto.UUID.generate()})
      assert response.status_code == 200
      assert response.body =~ "Log in to Semaphore"
    end

    test "organization in question uses okta" do
      organization = Support.Factories.organization(allowed_id_providers: ["okta"])

      FunRegistry.set!(
        Support.Fake.OrganizationService,
        :describe,
        InternalApi.Organization.DescribeResponse.new(
          status: Support.Factories.status_ok(),
          organization: organization
        )
      )

      sso_url = "https://test_org.okta.com/asdf"

      {:ok, response} =
        send_login_request(
          query: %{org_id: organization.org_id, redirect_to: "https://me.#{domain()}"}
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      assert cookie =~ "semaphore_redirect_to="
      assert response.status_code == 302
      assert location == sso_url
    end
  end

  describe "root path /" do
    test "redirects to /login when no query params" do
      {:ok, response} = send_login_request(path: "/")

      assert response.status_code == 302
      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert location == "https://id.#{domain()}/login"
    end

    test "redirects to /login with query params preserved" do
      {:ok, response} = send_login_request(path: "/", query: %{foo: "bar", baz: "qux"})

      assert response.status_code == 302
      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)

      assert location == "https://id.#{domain()}/login?baz=qux&foo=bar"
    end
  end

  describe "/signup" do
    test "shows normal signup page when user is not logged in" do
      {:ok, response} = send_login_request(path: "/signup")

      assert response.status_code == 200
      assert response.body =~ "Get started - Semaphore"
      assert response.body =~ "Try Cloud"
      assert response.body =~ "Signup with GitHub"
      assert response.body =~ "Signup with Bitbucket"
      refute response.body =~ "You're already logged in"
      refute response.body =~ "Continue to"
    end

    test "shows logged-in version when user is already logged in" do
      user_id = Ecto.UUID.generate()
      {:ok, _front_user} = Support.Factories.FrontUser.insert(id: user_id)
      {:ok, _rbac_user} = Support.Factories.RbacUser.insert(user_id)

      {:ok, response} =
        send_login_request(path: "/signup", headers: [{"x-semaphore-user-id", user_id}])

      assert response.status_code == 200
      assert response.body =~ "Get started - Semaphore"
      assert response.body =~ "You're already logged in"
      assert response.body =~ "Continue to"
      assert response.body =~ "https://me.#{domain()}"
      refute response.body =~ "Try Cloud"
      refute response.body =~ "Signup with GitHub"
      refute response.body =~ "Signup with Bitbucket"
    end

    test "an empty x-semaphore-user-id is treated as not logged in" do
      # A blank x-semaphore-user-id is normalized to no user, so the signup page
      # renders the not-logged-in variant.
      {:ok, response} =
        send_login_request(path: "/signup", headers: [{"x-semaphore-user-id", ""}])

      assert response.status_code == 200
      assert response.body =~ "Try Cloud"
      assert response.body =~ "Signup with GitHub"
      refute response.body =~ "You're already logged in"
    end

    test "renders signup page correctly when redirect_to param is present" do
      {:ok, response} =
        send_login_request(path: "/signup", query: %{redirect_to: "https://#{domain()}"})

      assert response.status_code == 200
      assert response.body =~ "Get started - Semaphore"
      assert response.body =~ "Try Cloud"
      assert response.body =~ "Signup with GitHub"
      assert response.body =~ "Signup with Bitbucket"
    end

    test "shows correct page for logged-in user even with redirect_to param" do
      user_id = Ecto.UUID.generate()
      {:ok, _front_user} = Support.Factories.FrontUser.insert(id: user_id)
      {:ok, _rbac_user} = Support.Factories.RbacUser.insert(user_id)

      {:ok, response} =
        send_login_request(
          path: "/signup",
          query: %{redirect_to: "https://#{domain()}"},
          headers: [{"x-semaphore-user-id", user_id}]
        )

      assert response.status_code == 200
      assert response.body =~ "You're already logged in"
      assert response.body =~ "Continue to"
    end
  end

  describe "when oidc is not configured" do
    setup do
      oidc = Application.get_env(:guard, :oidc)
      Application.put_env(:guard, :oidc, nil)

      on_exit(fn ->
        Application.put_env(:guard, :oidc, oidc)
      end)

      :ok
    end

    test "/oidc/login renders error" do
      {:ok, response} = send_login_request(path: "/oidc/login")

      assert response.status_code == 404
      assert response.body =~ "OIDC configuration is missing"
    end

    test "/oidc/callback redirects to legacy login" do
      {:ok, response} = send_login_request(path: "/oidc/callback")
      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)

      assert response.status_code == 302
      assert location == "https://id.localhost"
    end
  end

  describe "/oidc/login" do
    setup do
      bypass = Guard.Mocks.OpenIDConnect.discovery_document_server()
      disc_url = "http://localhost:#{bypass.port}/.well-known/openid-configuration"

      oidc = Application.get_env(:guard, :oidc)

      Application.put_env(:guard, :oidc, %{
        discovery_url: disc_url,
        client_id: "test_client_id",
        client_secret: "test_client_secret",
        manage_url: "http://localhost/manage"
      })

      on_exit(fn ->
        Application.put_env(:guard, :oidc, oidc)
      end)

      :ok
    end

    test "when oidc is configured renders login page with oidc providers" do
      {:ok, response} = send_login_request(path: "/oidc/login")

      assert response.status_code == 200

      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      assert cookie =~ "semaphore_auth_state="
      assert cookie =~ "secure; HttpOnly; SameSite=Lax"

      assert response.body =~ "/protocol/openid-connect/auth"
      assert response.body =~ "localhost"
      assert response.body =~ "test_client_id"
      assert response.body =~ "S256"
      assert response.body =~ "code"
    end
  end

  describe "/oidc/callback" do
    setup do
      bypass = Guard.Mocks.OpenIDConnect.discovery_document_server()
      disc_url = "http://localhost:#{bypass.port}/.well-known/openid-configuration"

      oidc = Application.get_env(:guard, :oidc)

      Application.put_env(:guard, :oidc, %{
        discovery_url: disc_url,
        client_id: "test_client_id",
        client_secret: "test_client_secret",
        manage_url: "http://localhost/manage"
      })

      on_exit(fn ->
        Application.put_env(:guard, :oidc, oidc)
      end)

      %{bypass: bypass, client_id: "test_client_id"}
    end

    test "when state is missing return 400" do
      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
      {:ok, response} = send_login_request(path: "/oidc/callback", headers: [{"cookie", cookie}])

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end) == nil

      assert response.status_code == 302
      assert location == "https://id.localhost"
    end

    test "when the state cookie is absent entirely, redirect instead of crashing" do
      # Regression: a user who refreshes or back-buttons a COMPLETED callback
      # replays /oidc/callback?code=...&state=... AFTER the state cookie was
      # deleted (success deletes it), so no cookie is sent at all. This is
      # distinct from "when state is missing return 400" above, which DOES send
      # the cookie and only omits the query state (hitting :invalid_state).
      # With no cookie, fetch_state_value returns {:error, _}; the handler must
      # redirect gracefully rather than raise a MatchError -> 500.
      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          query: %{code: "some-code", state: "some-state"}
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)

      assert response.status_code == 302
      assert location == "https://id.localhost"
    end

    test "when state do not match saved one return 400" do
      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: "test_state"}
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end) == nil

      assert response.status_code == 302
      assert location == "https://id.localhost"
    end

    test "when failed to exchange code for tokens", %{bypass: bypass} do
      Guard.Mocks.OpenIDConnect.expect_fetch_token_failure(bypass, %{"error" => "unauthorized"})

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end) == nil

      assert response.status_code == 302
      assert location == "https://id.localhost"
    end

    test "when id token is invalid", %{bypass: bypass} do
      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(
          %{client_id: "wrong_client_id"},
          %{email: "foo@example.com", id: "123", name: "Foo bar"}
        )

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => nil
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end) == nil

      assert response.status_code == 302
      assert location == "https://id.localhost"
    end

    test "when failed to encrypt the refresh token", %{bypass: bypass, client_id: client_id} do
      encryptor = Application.get_env(:guard, Guard.OIDC.TokenEncryptor)

      Application.put_env(:guard, Guard.OIDC.TokenEncryptor, module: {Guard.FailingEncryptor, []})

      {:ok, user} = Support.Factories.RbacUser.insert()
      {:ok, oidc_user} = Support.Factories.OIDCUser.insert(user.id)

      {:ok, _} =
        Support.Members.insert_user(
          id: user.id,
          email: user.email,
          name: user.name
        )

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user.oidc_user_id,
          name: "Foo Bar",
          email: "foo@example.com"
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end) == nil

      assert location == "https://id.localhost"

      Application.put_env(:guard, Guard.OIDC.TokenEncryptor, encryptor)
    end

    test "when oidc user is not provisioned but user with this email is already present", %{
      bypass: bypass,
      client_id: client_id
    } do
      name = "Foo Bar"
      email = "foo@example.com"
      oidc_user_id = Ecto.UUID.generate()
      url = "#{Application.get_env(:guard, :oidc)[:manage_url]}/users/#{oidc_user_id}"

      Tesla.Mock.mock_global(fn
        %{method: :get, url: ^url} ->
          json(%{
            "id" => oidc_user_id,
            "email" => email,
            "firstName" => "Foo",
            "lastName" => "Bar"
          })
      end)

      {:ok, user} = Support.Factories.RbacUser.insert(Ecto.UUID.generate(), name, email)

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user_id,
          name: user.name,
          email: user.email
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end) == nil

      assert location == "https://id.localhost"
    end

    test "when there is no user and name is empty", %{bypass: bypass, client_id: client_id} do
      name = ""
      email = "foo@example.com"
      oidc_user_id = Ecto.UUID.generate()
      url = "#{Application.get_env(:guard, :oidc)[:manage_url]}/users/#{oidc_user_id}"

      Tesla.Mock.mock_global(fn
        %{method: :get, url: "https://bitbucket.org/api/2.0/users/5a6add182da8542a51d3fbcc"} ->
          json(%{"uuid" => "{babc48bc-fc2c-46f8-aae0-34c5ec255ffb}", "nickname" => "radwo"})

        %{method: :get, url: "https://api.github.com/user/184065"} ->
          json(%{"id" => 184_065, "login" => "radwo"})

        %{method: :get, url: ^url} ->
          json(%{
            "id" => oidc_user_id,
            "email" => email,
            "firstName" => "",
            "lastName" => "",
            "federatedIdentities" => [
              %{"identityProvider" => "github", "userId" => "184065", "userName" => "radwo"},
              %{
                "identityProvider" => "bitbucket",
                "userId" => "5a6add182da8542a51d3fbcc",
                "userName" => "radwo2"
              },
              %{"identityProvider" => "gitlab", "userId" => "123", "userName" => "gitlab_user"}
            ]
          })
      end)

      assert Guard.Store.RbacUser.fetch_by_oidc_id(oidc_user_id) == {:error, :not_found}

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user_id,
          name: name,
          email: email
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      %{
        "id_provider" => "OIDC",
        "oidc_session_id" => session_id
      } = extarct_session_data_from_cookie(cookie)

      {:ok, session} = Guard.Store.OIDCSession.get(session_id)
      {:ok, user} = Guard.Store.RbacUser.fetch_by_oidc_id(oidc_user_id)
      {:ok, rha} = Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "github")

      {:ok, rha2} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "bitbucket")

      {:ok, rha3} = Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "gitlab")

      assert Guard.FrontRepo.RepoHostAccount.count(user.id) == 3

      assert session.user_id == user.id
      assert session.user_agent == "test-agent"
      assert session.ip_address == "127.0.0.1"

      assert user.name == "foo"
      assert user.email == email

      assert rha3.github_uid == "123"
      assert rha3.login == "gitlab_user"
      assert rha3.permission_scope == "user:email"
      assert rha3.repo_host == "gitlab"
      assert rha3.token == nil
      assert rha3.revoked == false
      assert rha3.name == "gitlab_user"

      assert rha2.github_uid == "{babc48bc-fc2c-46f8-aae0-34c5ec255ffb}"
      assert rha2.login == "radwo"
      assert rha2.permission_scope == "user:email"
      assert rha2.repo_host == "bitbucket"
      assert rha2.token == nil
      assert rha2.revoked == false
      assert rha2.name == "radwo"

      assert rha.github_uid == "184065"
      assert rha.login == "radwo"
      assert rha.permission_scope == "user:email"
      assert rha.repo_host == "github"
      assert rha.token == nil
      assert rha.revoked == false
      assert rha.name == "radwo"

      assert cookie =~ "secure; HttpOnly"
      assert location == "https://me.localhost?signup=true"
    end

    test "when there is no user", %{bypass: bypass, client_id: client_id} do
      name = "Foo Bar"
      email = "foo@example.com"
      oidc_user_id = Ecto.UUID.generate()
      url = "#{Application.get_env(:guard, :oidc)[:manage_url]}/users/#{oidc_user_id}"

      Tesla.Mock.mock_global(fn
        %{method: :get, url: "https://bitbucket.org/api/2.0/users/5a6add182da8542a51d3fbcc"} ->
          json(%{"uuid" => "{babc48bc-fc2c-46f8-aae0-34c5ec255ffb}", "nickname" => "radwo"})

        %{method: :get, url: "https://api.github.com/user/184065"} ->
          json(%{"id" => 184_065, "login" => "radwo"})

        %{method: :get, url: ^url} ->
          json(%{
            "id" => oidc_user_id,
            "email" => email,
            "firstName" => "Foo",
            "lastName" => "Bar",
            "federatedIdentities" => [
              %{"identityProvider" => "github", "userId" => "184065", "userName" => "radwo"},
              %{
                "identityProvider" => "bitbucket",
                "userId" => "5a6add182da8542a51d3fbcc",
                "userName" => "radwo2"
              },
              %{
                "identityProvider" => "gitlab",
                "userId" => "123123",
                "userName" => "gitlab_user"
              }
            ]
          })
      end)

      assert Guard.Store.RbacUser.fetch_by_oidc_id(oidc_user_id) == {:error, :not_found}

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user_id,
          name: name,
          email: email
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      %{
        "id_provider" => "OIDC",
        "oidc_session_id" => session_id
      } = extarct_session_data_from_cookie(cookie)

      {:ok, session} = Guard.Store.OIDCSession.get(session_id)
      {:ok, user} = Guard.Store.RbacUser.fetch_by_oidc_id(oidc_user_id)
      {:ok, rha} = Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "github")

      {:ok, rha2} =
        Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "bitbucket")

      {:ok, rha3} = Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "gitlab")

      assert Guard.FrontRepo.RepoHostAccount.count(user.id) == 3

      assert session.user_id == user.id
      assert session.user_agent == "test-agent"
      assert session.ip_address == "127.0.0.1"

      assert user.name == name
      assert user.email == email

      assert rha3.github_uid == "123123"
      assert rha3.login == "gitlab_user"
      assert rha3.permission_scope == "user:email"
      assert rha3.repo_host == "gitlab"
      assert rha3.token == nil
      assert rha3.revoked == false
      assert rha3.name == "gitlab_user"

      assert rha2.github_uid == "{babc48bc-fc2c-46f8-aae0-34c5ec255ffb}"
      assert rha2.login == "radwo"
      assert rha2.permission_scope == "user:email"
      assert rha2.repo_host == "bitbucket"
      assert rha2.token == nil
      assert rha2.revoked == false
      assert rha2.name == "radwo"

      assert rha.github_uid == "184065"
      assert rha.login == "radwo"
      assert rha.permission_scope == "user:email"
      assert rha.repo_host == "github"
      assert rha.token == nil
      assert rha.revoked == false
      assert rha.name == "radwo"

      assert cookie =~ "secure; HttpOnly"
      assert location == "https://me.localhost?signup=true"
    end

    test "a new user in the middle of an OAuth authorization goes back to it", %{
      bypass: bypass,
      client_id: client_id
    } do
      oidc_user_id = Ecto.UUID.generate()
      url = "#{Application.get_env(:guard, :oidc)[:manage_url]}/users/#{oidc_user_id}"
      authorize_url = "https://mcp.#{domain()}/mcp/oauth/authorize?client_id=semaphore-computer"

      Tesla.Mock.mock_global(fn
        %{method: :get, url: "https://api.github.com/user/184065"} ->
          json(%{"id" => 184_065, "login" => "radwo"})

        %{method: :get, url: ^url} ->
          json(%{
            "id" => oidc_user_id,
            "email" => "new@example.com",
            "firstName" => "New",
            "lastName" => "User",
            "federatedIdentities" => [
              %{"identityProvider" => "github", "userId" => "184065", "userName" => "radwo"}
            ]
          })
      end)

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user_id,
          name: "New User",
          email: "new@example.com"
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} =
        send_login_request(path: "/oidc/login", query: %{redirect_to: authorize_url})

      cookies =
        Enum.filter(response.headers, fn h -> elem(h, 0) == "set-cookie" end)
        |> Enum.map(fn {_, cookie} -> {"cookie", cookie} end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(path: "/oidc/callback", headers: cookies, query: %{state: state})

      assert response.status_code == 302
      assert {:ok, _} = Guard.Store.RbacUser.fetch_by_oidc_id(oidc_user_id)

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      assert location == authorize_url
    end

    test "when the user is blocked", %{bypass: bypass, client_id: client_id} do
      {:ok, user} = Support.Factories.RbacUser.insert()
      {:ok, oidc_user} = Support.Factories.OIDCUser.insert(user.id)

      {:ok, _} =
        Support.Members.insert_user(
          id: user.id,
          email: user.email,
          name: user.name,
          blocked_at: DateTime.utc_now() |> DateTime.truncate(:second)
        )

      {:ok, _} =
        Support.Members.insert_repo_host_account(
          login: "radwo",
          github_uid: "184065",
          user_id: user.id,
          token: "token",
          revoked: false,
          permission_scope: "repo"
        )

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user.oidc_user_id,
          name: "Foo Bar",
          email: "foo@example.com",
          github: %{uid: "184065", login: "radwo"}
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      nil = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      assert location == "https://id.localhost/blocked"
    end

    test "when login successful for github", %{bypass: bypass, client_id: client_id} do
      {:ok, user} = Support.Factories.RbacUser.insert()
      {:ok, oidc_user} = Support.Factories.OIDCUser.insert(user.id)

      {:ok, _} =
        Support.Members.insert_user(
          id: user.id,
          email: user.email,
          name: user.name
        )

      {:ok, _} =
        Support.Members.insert_repo_host_account(
          login: "radwo",
          github_uid: "184065",
          user_id: user.id,
          token: "token",
          revoked: false,
          permission_scope: "repo"
        )

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user.oidc_user_id,
          name: "Foo Bar",
          email: "foo@example.com",
          github: %{uid: "184065", login: "radwo"}
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      %{
        "id_provider" => "OIDC",
        "oidc_session_id" => session_id
      } = extarct_session_data_from_cookie(cookie)

      {:ok, session} = Guard.Store.OIDCSession.get(session_id)
      {:ok, rha} = Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "github")

      assert Guard.FrontRepo.RepoHostAccount.count(user.id) == 1

      assert session.user_id == user.id
      assert session.user_agent == "test-agent"
      assert session.ip_address == "127.0.0.1"

      assert rha.github_uid == "184065"
      assert rha.login == "radwo"
      assert rha.repo_host == "github"
      assert rha.token == "token"
      assert rha.revoked == false
      assert rha.permission_scope == "repo"

      assert cookie =~ "secure; HttpOnly"
      assert location == "https://me.localhost"
    end

    test "when login successful for gitlab", %{bypass: bypass, client_id: client_id} do
      {:ok, user} = Support.Factories.RbacUser.insert()
      {:ok, oidc_user} = Support.Factories.OIDCUser.insert(user.id)

      {:ok, _} =
        Support.Members.insert_user(
          id: user.id,
          email: user.email,
          name: user.name
        )

      {:ok, _} =
        Support.Members.insert_repo_host_account(
          login: "gitlab_user",
          github_uid: "123",
          user_id: user.id,
          token: "token",
          revoked: false,
          permission_scope: "repo",
          repo_host: "gitlab"
        )

      {token, _claims} =
        Guard.Mocks.OpenIDConnect.generate_openid_connect_token(%{client_id: client_id}, %{
          id: oidc_user.oidc_user_id,
          name: "Foo Bar",
          email: "foo@example.com",
          gitlab: %{uid: "123", login: "gitlab_user"}
        })

      Guard.Mocks.OpenIDConnect.expect_fetch_token(bypass, %{
        "token_type" => "Bearer",
        "id_token" => token,
        "access_token" => "MY_ACCESS_TOKEN",
        "refresh_token" => "OTHER_REFRESH_TOKEN",
        "expires_in" => 300
      })

      {:ok, response} = send_login_request(path: "/oidc/login")
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      {:ok, state} = extract_state_from_body(response.body)

      {:ok, response} =
        send_login_request(
          path: "/oidc/callback",
          headers: [{"cookie", cookie}],
          query: %{state: state}
        )

      assert response.status_code == 302

      {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
      {_, cookie} = Enum.find(response.headers, fn h -> elem(h, 0) == "set-cookie" end)

      %{
        "id_provider" => "OIDC",
        "oidc_session_id" => session_id
      } = extarct_session_data_from_cookie(cookie)

      {:ok, session} = Guard.Store.OIDCSession.get(session_id)
      {:ok, rha} = Guard.FrontRepo.RepoHostAccount.get_for_user_by_repo_host(user.id, "gitlab")

      assert Guard.FrontRepo.RepoHostAccount.count(user.id) == 1

      assert session.user_id == user.id
      assert session.user_agent == "test-agent"
      assert session.ip_address == "127.0.0.1"

      assert rha.github_uid == "123"
      assert rha.login == "gitlab_user"
      assert rha.repo_host == "gitlab"
      assert rha.token == "token"
      assert rha.revoked == false
      assert rha.permission_scope == "repo"

      assert cookie =~ "secure; HttpOnly"
      assert location == "https://me.localhost"
    end
  end

  ###
  ### Helper functions
  ###

  defp assert_callback_error_response(response) do
    {_, location} = Enum.find(response.headers, fn h -> elem(h, 0) == "location" end)
    schema = URI.parse(location)
    query = URI.decode_query(schema.query)

    assert response.status_code == 302
    assert schema.host == "me.localhost"
    assert schema.path == nil
    assert query["status"] == "error"
    assert query["code"] == "auth_failed"
    refute Map.has_key?(query, "message")
  end

  defp extarct_session_data_from_cookie(cookie) do
    case Regex.named_captures(~r/_sxtesting_session=(?<session>[\w%-]+);/, cookie) do
      nil -> %{}
      %{"session" => session} -> Guard.Session.decrypt_cookie(session)
    end
  end

  defp extract_state_from_body(body) do
    case Regex.named_captures(~r/state=(?<state>[\w-]+)&/, body) do
      nil -> {:error, nil}
      %{"state" => state} -> {:ok, state}
    end
  end

  defp domain, do: Application.get_env(:guard, :base_domain)

  defp cache_control(response) do
    response.headers
    |> Enum.find(fn {name, _} -> String.downcase(name) == "cache-control" end)
    |> elem(1)
  end

  defp nested_param(depth), do: "a" <> String.duplicate("[a]", depth - 1) <> "=1"

  defp https_headers, do: [{"x-forwarded-proto", "https"}, {"user-agent", "test-agent"}]
end
