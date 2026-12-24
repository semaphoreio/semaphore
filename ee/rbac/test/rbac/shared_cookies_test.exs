defmodule Rbac.SharedCookiesTest do
  @moduledoc """
  Cookies that this service shares with other services, and with its own older version while a
  deploy is running. Each side must read what the other one has written.
  """

  use ExUnit.Case, async: true

  alias Rbac.Utils.Http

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

  # Both cookies were written by an older version.
  @session_cookie "ZHpjS3VpeEFteVdjRU14VG04Sno1V2o2emgrUnVVVXFzRUtFc2d2ZkFidUFuYjNtUHVmS1VYQVM3U0hXWi9wd1Qz" <>
                    "YWhFRGNCcjFYVXJvMCtFNVFZYThsWWNib1doUHVCKzAxRmpSTHJmV3ZkZVFjdUlYODR5N0ZMeGJhNzBkTjhiNGZI" <>
                    "aklOanhReHJWcld3dFoydndHblRZbDVLc0ZOUXpOZGZkOWV6dDR5WVpDUXF6QlJBOHdXOUVFSlFRUGptdnM1VkJC" <>
                    "a1R2YkdNM1RXL2tBOTBKY05hYkFZQ1JDQjlHVTVrZ2NsQ0NIUjhmcHVZTHdSUzNDcVZSZVZPTU1BMXVGTjIvSnFZ" <>
                    "YjI2RGNqUkowQ2RVV0ZBTWR2bjZJc3JteTJmbVBweHdiY2tkays2d1BjU1drakEyUG9LMER2QW5ScGFpTnBDTnJD" <>
                    "TjB0MndtdldnOEpWQ0MxSHNadGVHSlpTUnY2Y1Bva1BxMWdBYlVOaTJ6ZGx4M3hIYnZHemJSOUVKUjJTd2JOYUpU" <>
                    "MkcrQ0NtMi9FaEIwdGgzNVNuNHlnTHhacWgxR2NXVT0tLS8rSzVDTlppRmFrdW56N0FNMG9leVE9PQ%3D%3D--95" <>
                    "440dc12d89de07bcbd70ae052adf476298ce8b"

  @session_content "04087b0f49220f657870697265735f6174063a0645546c2b078023a5f249221069645f70726f766964657206" <>
                     "3b00544922094f4b5441063b005449220f69705f61646472657373063b005449220e3132372e302e302e3106" <>
                     "3b005449220d6e65676174697665063b005469fed4fe49220b6e6573746564063b00547b064922096c697374" <>
                     "063b00545b08690649220632063b00545b004922096e6f6e65063b00543049220a736d616c6c063b0054690c" <>
                     "49220f757365725f6167656e74063b00544922174d6f7a696c6c612f352e302028c5bd617229063b00544922" <>
                     "1977617264656e2e757365722e757365722e6b6579063b00545b075b0649222939386232396166622d323435" <>
                     "302d343236622d623562332d386566353562333731396531063b005449220b706570706572063b0054492208" <>
                     "796573063b005454"

  # signed in December 2025, and valid for 95 years
  @redirect_cookie "XCP.VtoaYU0fuQx6st9OSngB4dku0qfoNv80igo-CGmzGyMnMS6xQoFzxHCgBNlct3_OKKvrh6XhVba2zZltsbxc" <>
                     "29weRQF5EbPav_xeylT2orIznXcL7glUzhxNk3KB8wE4_lbH_-o3I9V61i8"
  @redirect "https://org.localhost/projects?page=2"

  describe "session" do
    test "a cookie of an older version is read" do
      assert Rbac.Session.decrypt_cookie(@session_cookie) == @session
    end

    test "the content is written with the same bytes" do
      assert Base.encode16(ExMarshal.encode(@session), case: :lower) == @session_content
    end

    test "numbers with a fraction are written as Ruby reads them" do
      assert ExMarshal.encode(1.5) == <<4, 8, ?f, 8, "1.5">>
      assert ExMarshal.encode(Decimal.new("12.30")) == <<4, 8, "u:\x0FBigDecimal\x0D18:12.30">>
    end

    test "a cookie that was changed, or has another key, is an empty session" do
      [content, signature] = String.split(@session_cookie, "--", parts: 2)

      for cookie <- [
            "",
            "garbage",
            content,
            String.replace_prefix(@session_cookie, "ZH", "ZG"),
            content <> "--" <> String.replace(signature, "9", "8"),
            content <> "--" <> String.duplicate("0", 40)
          ] do
        assert Rbac.Session.decrypt_cookie(cookie) == %{}
      end
    end
  end

  describe "redirect after the sign-in" do
    test "a cookie of another service is read" do
      assert redirect(@redirect_cookie) == @redirect
      assert redirect(write("https://localhost/a")) == "https://localhost/a"
    end

    test "everything else leads to the default page" do
      assert redirect(nil) == "/"
      assert redirect("garbage") == "/"
      assert redirect(String.replace_suffix(@redirect_cookie, "i8", "A8")) == "/"
      assert redirect(write("https://localhost.example.com/a")) == "/"
      assert redirect(write("https://localhost/a", signed_at: 1_704_448_800)) == "/"
      assert redirect(write("https://localhost/a", key: "other_cookie")) == "/"
    end
  end

  defp redirect(cookie) do
    conn = Plug.Test.conn(:get, "/")
    header = if cookie, do: "semaphore_redirect_to=#{cookie}", else: "other=1"

    conn
    |> Map.put(:secret_key_base, secret())
    |> Plug.Conn.put_req_header("cookie", header)
    |> Http.fetch_redirect_value("/")
  end

  # What Plug writes for a cookie with `encrypt: true`.
  defp write(url, options \\ []) do
    {key, options} = Keyword.pop(options, :key, "semaphore_redirect_to_cookie")
    options = Keyword.put(options, :max_age, 30 * 60)
    Plug.Crypto.encrypt(secret(), key, :erlang.term_to_binary(url), options)
  end

  defp secret, do: Application.fetch_env!(:rbac, :session_secret_key_base)
end
