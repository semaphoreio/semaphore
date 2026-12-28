defmodule Guard.SharedCookiesTest do
  @moduledoc """
  Cookies that this service shares with other services, and with its own older version while a
  deploy is running. Each side must read what the other one has written.
  """

  use ExUnit.Case, async: true

  alias Guard.Utils.Http

  # All cookies here were written by an older version.
  @session %{
    "id_provider" => "OKTA",
    "expires_at" => 4_070_908_800,
    "ip_address" => "127.0.0.1",
    "user_agent" => "Mozilla/5.0 (Žar)",
    "warden.user.user.key" => [["98b29afb-2450-426b-b5b3-8ef55b3719e1"], "pepper"],
    "none" => nil,
    "yes" => true,
    "small" => 7,
    "negative" => -300,
    "nested" => %{"list" => [1, "2", []]}
  }

  @session_cookie "bmRReld4NWQ4aDZTU2pZRlVOUlhyMjBOSFdmN1p0RmtzMTFDT3JUTnUvUXAxWmFwSU1HWl" <>
                    "ZXZTdiREYydU5OeG5UM2JQSWcxbVg5Q2tnTjlZOHVKa0F0VnFrNDFtQjR0ZDl0akpsZmV3" <>
                    "SDAxenhyTDZ0ZDRJQzJKT0dTR1d5TXlWRzMvZVI3dXd1SllwR1RuY1RyemVKRHpHR3dTRU" <>
                    "I1OS9PRG1FTm95TWFpSlVvOExkU1JtS2RtWmdBMXJGNTg5b1NmUCs1UXlmd2J0ZkpkdEhU" <>
                    "Wnl5OVhkckxodXYwTURYYmJsYlJKU3lyU0xUbWpjUHJSUmVwY1pIdGE4VTVxNTZjZkdXSE" <>
                    "9DMVlaNDNoNlcrbnc5dVd0SFQ0WnVjUi9YUWt5TTZKRUZ4OHNZbUwxUDNjdWdYcU1LT2p1" <>
                    "aEt3cVgrc2Uwd2pBYWZXVGIxSENQSWFDajFhdG95cEROOGNRNVphWldGSnhpS2FCVy9sTk" <>
                    "ZXUE16U1BSd0tzV3BuVVlxcTRWeU1oN2RpcXVkUFVFcCtCS3RSSE81SGR1VkE0R1RWR0t1" <>
                    "SS9yZVVROD0tLVpTaVlLbHJEMzl2MHdScmxxLzNNanc9PQ%3D%3D--4487a4a177222d10" <>
                    "f6bd516326b59e37f2defd77"

  @session_content "04087b0f49220f657870697265735f6174063a0645546c2b078023a5f249221069645" <>
                     "f70726f7669646572063b00544922094f4b5441063b005449220f69705f6164647265" <>
                     "7373063b005449220e3132372e302e302e31063b005449220d6e65676174697665063" <>
                     "b005469fed4fe49220b6e6573746564063b00547b064922096c697374063b00545b08" <>
                     "690649220632063b00545b004922096e6f6e65063b00543049220a736d616c6c063b0" <>
                     "054690c49220f757365725f6167656e74063b00544922174d6f7a696c6c612f352e30" <>
                     "2028c5bd617229063b005449221977617264656e2e757365722e757365722e6b65790" <>
                     "63b00545b075b0649222939386232396166622d323435302d343236622d623562332d" <>
                     "386566353562333731396531063b005449220b706570706572063b005449220879657" <>
                     "3063b005454"

  @oidc_session_cookie "Y29QYzFtNklQbjN2MFJGU0JJbFY0eFNsOU45RFBYSTdoSEI4RzZ6b3ZhTlBKOUlva" <>
                         "0ZIVXpKVGNDNnRPZ1dTVS9CNC91dDgrclpTR0F1cXpMNXVseUprdHF6S0hydDE5aU" <>
                         "dLcFNGVUZ5djNBTUVNQ09SZ1VDbVo0U3RRMUxreTd2MmpEaEZHTGlZM09nVzhKUlp" <>
                         "LYUU5Mk02Zm80ZDFmK2tOZWF4eTZPSnFJbnVPa0krdVJQS0NhS2tEdlZuajFjLS1n" <>
                         "OFowMlRkRUhCT1VkOXpPVnBpZmN3PT0%3D--fb0e143e5f557d46b0f9c8443ccf1" <>
                         "14c5dcb55a5"

  @id "7a1c3cd8-0d4c-4d0c-8a4c-3f4d3a1b2c5e"

  # These are valid for 95 years.
  @login_cookie "XCP.ycTybhHc-fsTZWdNZ5VF1g5sLKbE7d4ttIHetRCYxgNkwXbFOQc3E6Hrg9VZEWgoCsOn" <>
                  "aBcarBa44fNqXOMw9zOrLMBchchFYFBD2LgQ7wALv7_vNNqgJu2J"

  @code_cookie "XCP.zexgqKqMIi4oveQEQh6LrsC62GJ4AW7fIHLHBaPbut4PavTeTDf-XyPeWQhzj02GLb3pR" <>
                 "bTGxh44X_jY_7YOPFxy7ndtK_MnIOdTxZgHssZEB5etd2GWJBQw8xBaz_4MMxEAXYziWneNwH" <>
                 "LP6MGbC6VvofHrCTX80wwhIGfmtvZ-AguE7ynnpoARYSOHB9ctac4DyypyTXfTCfUXvXjdWYT" <>
                 "KRj18XMyBEDMztsUojehRntWqvctw8ZgR"

  @return_cookie "XCP.I2EDad7n7o6mdu9kE0-WCFT-Pz6r786bZMJMsrgdoOSfQXcvoX0ECsfGCWbQZ71SP4X" <>
                   "8DnRtBA6yn-xuwpBZg0b7mdAhVtFhQBugWFEjTIvA0k5IrpFuuNxTc34em_rvoQdmR8IZc7" <>
                   "gqWpThTUJsNrJD9HFugE_J_pkyBkAUVNQ15CdshXZ3xSC7NqQNEaZ2KzEkjfmupg"

  @consent_cookie "XCP.RC-HazZmqIJmb8yFwWuK6udDj88qf58Gmp2n4pFP37Jedaq1mNjH-zUA_ACdSQlMVi" <>
                    "uHS3C5Wdo3vf-jaI1TYbo_8P5CAePWlL2ke_3EHFBQwjztye1kCuWDKNC2XP-bxIlxcxe6" <>
                    "z5LCv2dPqI83H0lAG82EODURKIfQYCFWqdNf7uEC1sOflNADz7UkueSF8bQ1kCyyYq8HQ8" <>
                    "TWOTq89RqoTK9zUMq5JAlZ8P0y"

  @redirect_cookie "XCP.vQ7CJAyQGITtYd6U-b3Hj3k4T4oh0mOeXUIt7u4Om6fqfnG62COKyHUtOAnNOK_mj" <>
                     "vlIRdgOCMzC4jFM68UIoKq9MJJoPQg7BZwo-8zwnv3z89J_4tKsMnwiQdi5F45oVYkOsB" <>
                     "d3Il9fdD0"

  describe "session" do
    test "a cookie of an older version is read" do
      assert Guard.Session.decrypt_cookie(@session_cookie) == @session

      assert Guard.Session.deserialize_from_cookie(@session_cookie) ==
               {:ok,
                {"OKTA", %{id: "98b29afb-2450-426b-b5b3-8ef55b3719e1", salt: "pepper"}, %{},
                 %{
                   expires_at: 4_070_908_800,
                   ip_address: "127.0.0.1",
                   user_agent: "Mozilla/5.0 (Žar)"
                 }}}

      assert Guard.Session.deserialize_from_cookie(@oidc_session_cookie) ==
               {:ok, {"OIDC", %{}, %{id: @id}, %{ip_address: "", user_agent: ""}}}
    end

    test "the content is written with the same bytes" do
      assert Base.encode16(ExMarshal.encode(@session), case: :lower) == @session_content
    end

    test "a cookie that is written here is read here" do
      assert @session |> Guard.Session.encrypt_cookie() |> Guard.Session.decrypt_cookie() ==
               @session
    end

    test "a cookie that was changed, or has another key, is an empty session" do
      [content, signature] = String.split(@session_cookie, "--", parts: 2)
      <<first, rest::binary>> = signature
      changed = if first == ?1, do: ?2, else: ?1

      for cookie <- [
            "",
            "garbage",
            content,
            "A" <> @session_cookie,
            content <> "--" <> <<changed>> <> rest,
            content <> "--" <> String.duplicate("0", 40)
          ] do
        assert Guard.Session.decrypt_cookie(cookie) == %{}
      end
    end

    test "is set for all subdomains, with the options that browsers read" do
      conn =
        Plug.Test.conn(:get, "/")
        |> Map.put(:secret_key_base, secret())
        |> Guard.Session.setup([])
        |> Plug.Conn.fetch_session()
        |> Plug.Conn.put_session("a", "b")
        |> Plug.Conn.send_resp(200, "")

      [cookie] = Plug.Conn.get_resp_header(conn, "set-cookie")
      [value | options] = String.split(cookie, "; ")
      [name, value] = String.split(value, "=", parts: 2)

      assert name == Application.fetch_env!(:guard, :session_key)
      assert Guard.Session.decrypt_cookie(value) == %{"a" => "b"}

      assert Enum.sort(options) ==
               ["HttpOnly", "SameSite=Lax", "domain=.localhost", "path=/", "secure"]
    end
  end

  # A sign-in may start on the older version and end on this one.
  describe "a sign-in that is under way" do
    test "is read in all its forms" do
      # A cookie holds atoms, and only known ones are read.
      Code.ensure_loaded!(Guard.Id.Api)

      assert state("semaphore_auth_state", @login_cookie) == {:ok, {"state", "verifier"}}

      assert state("semaphore_auth_state", @code_cookie) ==
               {:ok, {"state", "verifier", %{device_row_id: @id, user_code_display: "BCDF-GHJK"}}}

      assert state("semaphore_auth_state", @return_cookie) ==
               {:ok, {"state", "verifier", %{device_return: true, user_code_prefill: "BCDFGHJK"}}}

      assert state("semaphore_cli_device_consent", @consent_cookie) ==
               {:ok, {@id, @id, "create", "BCDF-GHJK"}}
    end

    test "is not read when it was changed, is too old, or belongs to another cookie" do
      assert {:error, _} = state("semaphore_auth_state", nil)
      assert {:error, _} = state("semaphore_auth_state", "garbage")
      assert {:error, _} = state("semaphore_auth_state", @login_cookie <> "A")
      assert {:error, _} = state("semaphore_auth_state", @consent_cookie)
      assert {:error, _} = state("semaphore_auth_state", write({"s", "v"}, 1_704_448_800))
      assert {:ok, {"s", "v"}} = state("semaphore_auth_state", write({"s", "v"}, now()))
    end

    test "is written with the options that browsers read" do
      for {key, options} <- [
            {"semaphore_auth_state", ["SameSite=Lax"]},
            {"semaphore_redirect_to", ["SameSite=None", "domain=.localhost"]}
          ] do
        conn = conn() |> Http.put_state_value(key, {"s", "v"}) |> Plug.Conn.send_resp(200, "")
        [cookie] = Plug.Conn.get_resp_header(conn, "set-cookie")
        [value | written] = String.split(cookie, "; ")
        [^key, value] = String.split(value, "=", parts: 2)

        assert state(key, value) == {:ok, {"s", "v"}}

        assert Enum.sort(Enum.reject(written, &(&1 =~ "expires="))) ==
                 Enum.sort(options ++ ["HttpOnly", "max-age=1800", "path=/", "secure"])
      end
    end
  end

  describe "the page after the sign-in" do
    test "is read from a cookie of another service" do
      assert redirect(@redirect_cookie) == "https://org.localhost/projects?page=2"
    end

    test "is the default one without a good cookie" do
      assert redirect(nil) == "/"
      assert redirect("garbage") == "/"
      assert redirect(@redirect_cookie <> "A") == "/"
    end
  end

  # What a user can write into `redirect_to`. Only our own domain is a target.
  test "addresses that may follow a sign-in" do
    for {url, accepted?} <- [
          {"https://localhost", true},
          {"https://org.localhost/a?b=c#d", true},
          {"https://org.localhost:8443/", true},
          {"https://user@org.localhost/", true},
          {"https://ORG.localhost/", true},
          {"https://org.LOCALHOST/", false},
          {"https://org.localhost.example.com/", false},
          {"https://example.com/.localhost", false},
          {"https://example.com?.localhost", false},
          {"https://example.com#.localhost", false},
          {"https://org.localhost@example.com/", false},
          {"//example.com", false},
          {"/projects", false},
          {"", false}
        ] do
      expected = if accepted?, do: url, else: "default"
      assert {url, Http.validate_url(url, "default")} == {url, expected}
    end
  end

  defp conn, do: Plug.Test.conn(:get, "/") |> Map.put(:secret_key_base, secret())

  defp with_cookie(_key, nil), do: conn()
  defp with_cookie(key, value), do: Plug.Conn.put_req_header(conn(), "cookie", "#{key}=#{value}")

  defp state(key, value) do
    with {:ok, state, _conn} <- key |> with_cookie(value) |> Http.fetch_state_value(key) do
      {:ok, state}
    end
  end

  defp redirect(cookie) do
    "semaphore_redirect_to" |> with_cookie(cookie) |> Http.fetch_redirect_value("/")
  end

  # What Plug writes for a cookie with `encrypt: true`
  defp write(value, signed_at) do
    options = [max_age: 30 * 60, signed_at: signed_at]
    key = "semaphore_auth_state_cookie"
    Plug.Crypto.encrypt(secret(), key, :erlang.term_to_binary(value), options)
  end

  defp now, do: System.os_time(:second)

  defp secret, do: Application.fetch_env!(:guard, :session_secret_key_base)
end
