defmodule Guard.McpOAuth.ConsentTest do
  use ExUnit.Case, async: false

  alias Guard.McpOAuth.Consent

  describe "display_name/2" do
    test "keeps an ordinary name as it is" do
      assert Consent.display_name("Example MCP Client", "mcp_x") == "Example MCP Client"
      assert Consent.display_name("Cursor ✨ 日本語", "mcp_x") == "Cursor ✨ 日本語"
    end

    test "drops control and invisible formatting characters" do
      assert Consent.display_name("Sema\u202ephore\u200b\n\tApp", "mcp_x") == "SemaphoreApp"
    end

    test "cuts long names to 60 characters" do
      shown = Consent.display_name(String.duplicate("a", 200), "mcp_x")

      assert String.length(shown) == 60
      assert String.ends_with?(shown, "…")
      assert Consent.display_name(String.duplicate("a", 60), "mcp_x") == String.duplicate("a", 60)
    end

    test "falls back to the client_id when nothing usable is left" do
      assert Consent.display_name(nil, "mcp_x") == "mcp_x"
      assert Consent.display_name("", "mcp_x") == "mcp_x"
      assert Consent.display_name(" \u202e\u200b ", "mcp_x") == "mcp_x"
      assert Consent.display_name("\u3164\u2800\u115f\uffa0", "mcp_x") == "mcp_x"
      assert Consent.display_name(<<0xFF, 0xFE>>, "mcp_x") == "mcp_x"
    end
  end

  describe "redirect_destination/1" do
    test "loopback redirects are an app on this computer" do
      assert Consent.redirect_destination("http://localhost:3000/callback") ==
               {"localhost:3000", :local}

      assert Consent.redirect_destination("http://127.0.0.1:33418/cb") ==
               {"127.0.0.1:33418", :local}
    end

    test "remote redirects show the host, and the port only when it is not the default" do
      assert Consent.redirect_destination("https://app.example.com/cb") ==
               {"app.example.com", :remote}

      assert Consent.redirect_destination("https://app.example.com:8443/cb") ==
               {"app.example.com:8443", :remote}
    end

    test "userinfo never passes for the host and is flagged" do
      assert Consent.redirect_destination("https://semaphoreci.com@attacker.example/cb") ==
               {"attacker.example", :unusual}
    end

    test "IPv6 loopback is local" do
      assert Consent.redirect_destination("http://[::1]:8080/cb") == {"[::1]:8080", :local}
    end

    test "a backslash never shows a host the browser would not go to" do
      # Browsers read a backslash as a slash: these all deliver to evil.example.
      for uri <- [
            "https://evil.example\\@semaphoreci.com/cb",
            "https://evil.example:443\\@semaphoreci.com/cb",
            "https://evil.example\\.semaphoreci.com/cb"
          ] do
        {shown, kind} = Consent.redirect_destination(uri)

        assert kind == :unusual, uri
        refute shown == "semaphoreci.com", uri
        refute shown =~ "\\", uri
      end
    end

    test "whitespace and control characters are flagged" do
      assert {_, :unusual} = Consent.redirect_destination("https://app.example.com/c b")
      assert {_, :unusual} = Consent.redirect_destination("https://app.example.com/cb\t")
      assert {_, :unusual} = Consent.redirect_destination("cursor://x/c\nb")
    end

    test "hosts outside letters, digits, dots and dashes are flagged" do
      assert {"evil.example%2Ccom", :unusual} =
               Consent.redirect_destination("https://evil.example,com/cb")
    end

    test "private-use schemes are an app on this computer" do
      assert Consent.redirect_destination("cursor://anysphere.cursor-mcp/oauth/callback") ==
               {"cursor:", :app}

      assert Consent.redirect_destination("com.example.app:/oauth/cb") ==
               {"com.example.app:", :app}

      assert Consent.redirect_destination("CURSOR://localhost/cb") == {"cursor:", :app}
    end

    test "anything without a host or scheme is unknown" do
      assert Consent.redirect_destination("not a uri") == {"unknown", :unusual}
      assert Consent.redirect_destination("/relative/cb") == {"unknown", :unusual}
      assert Consent.redirect_destination("https:///cb") == {"unknown", :unusual}
      assert Consent.redirect_destination(nil) == {"unknown", :unusual}
    end
  end

  describe "max_access_days/0" do
    test "is the refresh token family's max age in days, at least one" do
      original = Application.fetch_env!(:guard, :mcp_oauth_refresh_token_max_age_seconds)

      on_exit(fn ->
        Application.put_env(:guard, :mcp_oauth_refresh_token_max_age_seconds, original)
      end)

      Application.put_env(:guard, :mcp_oauth_refresh_token_max_age_seconds, 7_776_000)
      assert Consent.max_access_days() == 90

      Application.put_env(:guard, :mcp_oauth_refresh_token_max_age_seconds, 60)
      assert Consent.max_access_days() == 1
    end
  end
end
