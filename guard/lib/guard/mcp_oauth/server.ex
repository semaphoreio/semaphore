defmodule Guard.McpOAuth.Server do
  @moduledoc """
  MCP OAuth 2.0 Authorization Server.

  Implements OAuth 2.0 endpoints for MCP client authentication:
  - /.well-known/oauth-authorization-server (RFC 8414)
  - /.well-known/openid-configuration (OIDC discovery for compatibility)
  - /register (RFC 7591 - Dynamic Client Registration)
  - /authorize (Authorization endpoint)
  - /token (Token endpoint)
  - /grant-selection (Consent UI)

  Guard acts as the OAuth Authorization Server, minting JWTs with HS256, or with
  RS256 for semaphore.computer's client.
  """

  require Logger

  use Plug.Router

  alias Guard.McpOAuth.{Authorize, Computers, Consent, JWT, Metadata, Register, Token}
  alias Guard.Store.{McpOAuthAuthCode, McpOAuthClient}

  # Note: Plug.Parsers is NOT used here because Guard.Id.Api already parses
  # the body before forwarding to this router. Adding Plug.Parsers here
  # would attempt to re-read an already-consumed body.

  plug(:match)
  plug(:dispatch)

  @auth_code_ttl_seconds 600

  # ====================
  # Protected Resource Metadata (RFC 9728)
  # ====================

  get "/.well-known/oauth-protected-resource" do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "GET, OPTIONS")
    |> send_resp(200, Metadata.get_resource_metadata_json())
  end

  options "/.well-known/oauth-protected-resource" do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "GET, OPTIONS")
    |> send_resp(204, "")
  end

  # ====================
  # Authorization Server Metadata (RFC 8414)
  # ====================

  get "/.well-known/oauth-authorization-server" do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> send_resp(200, Metadata.get_metadata_json())
  end

  # CORS preflight for metadata
  options "/.well-known/oauth-authorization-server" do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "GET, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "content-type, mcp-protocol-version")
    |> send_resp(204, "")
  end

  # ====================
  # OpenID Connect Discovery (for OIDC-compliant clients)
  # Some MCP clients use OIDC discovery instead of RFC 8414
  # Path insertion: /mcp/oauth/.well-known/openid-configuration
  # ====================

  get "/.well-known/openid-configuration" do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> send_resp(200, Metadata.get_metadata_json())
  end

  # CORS preflight for OIDC metadata
  options "/.well-known/openid-configuration" do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "GET, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "content-type, mcp-protocol-version")
    |> send_resp(204, "")
  end

  # ====================
  # JWKS Endpoint (for OIDC compatibility)
  # Note: MCP tokens are HS256 (symmetric HMAC), and validated server-side by
  # the resource server; their keys cannot be exposed via JWKS (would leak the
  # secret). Only the RS256 key of semaphore.computer's tokens is published.
  # ====================

  get "/jwks" do
    jwks = %{
      "keys" => Computers.jwks()
    }

    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("cache-control", "public, max-age=3600")
    |> send_resp(200, Jason.encode!(jwks))
  end

  # CORS preflight for JWKS
  options "/jwks" do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "GET, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "content-type")
    |> send_resp(204, "")
  end

  # ====================
  # Dynamic Client Registration (RFC 7591)
  # ====================

  post "/register" do
    body = conn.body_params

    Logger.debug("[McpOAuth.Server] DCR request received")

    case Register.register(body) do
      {:ok, response} ->
        Logger.debug("[McpOAuth.Server] DCR successful: client_id=#{response["client_id"]}")

        conn
        |> put_resp_content_type("application/json")
        |> put_resp_header("access-control-allow-origin", "*")
        |> send_resp(201, Jason.encode!(response))

      {:error, error_response} ->
        Logger.warning("[McpOAuth.Server] DCR failed: #{inspect(error_response)}")

        conn
        |> put_resp_content_type("application/json")
        |> put_resp_header("access-control-allow-origin", "*")
        |> send_resp(400, Jason.encode!(error_response))
    end
  end

  # CORS preflight for register
  options "/register" do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "POST, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "content-type")
    |> send_resp(204, "")
  end

  # ====================
  # Authorization Endpoint
  # ====================

  get "/authorize" do
    Logger.debug("[McpOAuth.Server] Authorization request: client_id=#{conn.params["client_id"]}")

    case Authorize.validate_request(conn.params) do
      {:ok, validated_params} ->
        # Check if user is authenticated (has session)
        case get_authenticated_user(conn) do
          {:ok, user} ->
            if Computers.client?(validated_params.client_id) do
              do_handle_grant_selection(conn, user.id, conn.params)
            else
              render_grant_selection(conn, validated_params, user)
            end

          {:error, :not_authenticated} ->
            # User not authenticated, redirect to login
            redirect_to_login(conn, validated_params)
        end

      {:error, %{type: :direct} = error} ->
        # Cannot redirect, show error directly
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(
          400,
          Jason.encode!(%{
            error: error.error,
            error_description: error.error_description
          })
        )

      {:error, %{type: :redirect} = error} ->
        # Can redirect with error
        redirect_url =
          Authorize.build_error_redirect(
            error.redirect_uri,
            error.error,
            error.error_description,
            error.state
          )

        conn
        |> put_resp_header("location", redirect_url)
        |> send_resp(302, "")
    end
  end

  # ====================
  # Grant Selection UI (Consent)
  # ====================

  get "/grant-selection" do
    # This is called after login redirect returns to /authorize
    # which then redirects here with OAuth params in session
    render_grant_selection_form(conn)
  end

  post "/grant-selection" do
    # Process consent form submission
    handle_grant_selection(conn)
  end

  # ====================
  # Token Endpoint
  # ====================

  post "/token" do
    body = conn.body_params

    Logger.debug("[McpOAuth.Server] Token request: grant_type=#{body["grant_type"]}")

    case Token.exchange(body) do
      {:ok, response} ->
        Logger.debug("[McpOAuth.Server] Token issued successfully")

        conn
        |> put_resp_content_type("application/json")
        |> put_resp_header("access-control-allow-origin", "*")
        |> put_resp_header("cache-control", "no-store")
        |> put_resp_header("pragma", "no-cache")
        |> send_resp(200, Jason.encode!(response))

      {:error, error_response} ->
        Logger.warning("[McpOAuth.Server] Token request failed: #{inspect(error_response)}")

        conn
        |> put_resp_content_type("application/json")
        |> put_resp_header("access-control-allow-origin", "*")
        |> send_resp(400, Jason.encode!(error_response))
    end
  end

  # CORS preflight for token
  options "/token" do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "POST, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "content-type")
    |> send_resp(204, "")
  end

  # Catch-all
  match _ do
    send_resp(conn, 404, "Not Found")
  end

  # ====================
  # Private Functions
  # ====================

  defp get_authenticated_user(conn) do
    # Identity for the OAuth grant is taken from guard's authenticated web-login
    # session and then resolved against the active-user store, so a blocked or
    # deactivated account, or a warden session whose salt no longer matches
    # (password reset / sign-out-everywhere), is rejected even with a live
    # cookie. Mirrors Guard.GrpcServers.AuthServer.get_user/1 and is independent
    # of any x-semaphore-user-id request header. An unauthenticated request is
    # redirected to the OIDC login by the caller.
    with {:ok, identity} <- session_identity(conn),
         {:ok, user} <- resolve_active_user(identity) do
      {:ok, user}
    else
      _ -> {:error, :not_authenticated}
    end
  end

  # Resolves the session identity from the authenticated session cookie.
  # Mirrors Guard.GrpcServers.AuthServer: an OIDC web sign-in stores
  # id_provider="OIDC" plus an oidc_session_id backed by a DB session row and
  # yields the user id; a legacy Devise/warden sign-in stores [[user.id],
  # user.salt] in warden.user.user.key and yields the id plus the salt. Both
  # live inside the signed and encrypted session cookie. Anything else is
  # treated as unauthenticated.
  defp session_identity(conn) do
    case get_session(conn, "id_provider") do
      "OIDC" -> oidc_session_identity(conn)
      _ -> warden_session_identity(conn)
    end
  end

  defp oidc_session_identity(conn) do
    # valid_for_auth?/1 gates on BOTH expiry and a present refresh token. The MCP
    # flow consumes the session as identity but never refreshes it, so a revoked
    # session (refresh_token_enc nulled, expires_at still in the future) must be
    # rejected here exactly as Guard.GrpcServers.AuthServer.process_session/3
    # rejects it. Sharing the predicate keeps the two from drifting.
    with session_id when is_binary(session_id) and session_id != "" <-
           get_session(conn, "oidc_session_id"),
         {:ok, session} <- Guard.Store.OIDCSession.get(session_id),
         true <- Guard.Store.OIDCSession.valid_for_auth?(session) do
      {:ok, {:id, session.user_id}}
    else
      _ -> :error
    end
  end

  defp warden_session_identity(conn) do
    case get_session(conn, "warden.user.user.key") do
      [[user_id], salt] when is_binary(user_id) and user_id != "" and is_binary(salt) ->
        {:ok, {:id_and_salt, user_id, salt}}

      _ ->
        :error
    end
  end

  # Resolves the session identity to an ACTIVE front user. Both
  # active_user_by_id/1 and active_user_by_id_and_salt/2 filter out
  # blocked_at / deactivated accounts (and the salt variant secure-compares the
  # session salt against the stored one), so a blocked, deactivated or
  # salt-revoked account resolves to {:error, :not_found}. Mirrors
  # Guard.GrpcServers.AuthServer.get_user/1.
  defp resolve_active_user({:id, user_id}) do
    Guard.FrontRepo.User.active_user_by_id(user_id)
  end

  defp resolve_active_user({:id_and_salt, user_id, salt}) do
    Guard.FrontRepo.User.active_user_by_id_and_salt(user_id, salt)
  end

  # sobelow_skip ["XSS.SendResp"]
  defp render_grant_selection(conn, validated_params, user) do
    # Every client that reaches this screen registered itself (DCR): its name is
    # its own claim. The redirect host shown is derived from the same
    # redirect_uri submitted in the form below.
    client_name = Consent.display_name(validated_params.client_name, validated_params.client_id)
    {redirect_host, redirect_kind} = Consent.redirect_destination(validated_params.redirect_uri)

    html_response = """
    <!DOCTYPE html>
    <html>
    <head>
      <title>Authorize MCP Access</title>
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 0; padding: 40px; background: #f5f5f5; }
        .container { max-width: 500px; margin: 0 auto; background: white; padding: 30px; border-radius: 8px; box-shadow: 0 2px 10px rgba(0,0,0,0.1); }
        h1 { color: #333; margin-top: 0; font-size: 24px; }
        .client-info { background: #f8f9fa; padding: 15px; border-radius: 4px; margin: 20px 0; }
        .client-name { font-weight: bold; color: #333; overflow-wrap: anywhere; }
        .unverified { display: inline-block; margin-left: 6px; padding: 2px 8px; border-radius: 10px; background: #fff3cd; color: #7a5b00; border: 1px solid #e0c060; font-size: 12px; font-weight: bold; vertical-align: middle; }
        .name-note { color: #666; font-size: 13px; margin: 8px 0 0; }
        .redirect-info { border: 1px solid #e0c060; background: #fffbea; padding: 15px; border-radius: 4px; margin: 20px 0; }
        .redirect-host { display: block; font-family: SFMono-Regular, Menlo, Consolas, monospace; font-size: 18px; font-weight: bold; color: #222; margin: 6px 0; overflow-wrap: anywhere; }
        .redirect-uri { font-family: SFMono-Regular, Menlo, Consolas, monospace; font-size: 12px; color: #666; overflow-wrap: anywhere; }
        .warning { color: #a12a2a; font-size: 13px; font-weight: bold; }
        .scope-info { margin: 20px 0; }
        .scope-item { padding: 8px 0; border-bottom: 1px solid #eee; }
        .scope-item:last-child { border-bottom: none; }
        .user-info { color: #666; font-size: 14px; margin-bottom: 20px; }
        .trust-note { color: #444; font-size: 13px; }
        .buttons { display: flex; gap: 10px; margin-top: 20px; }
        .buttons button, .buttons a { display: inline-flex; align-items: center; justify-content: center; padding: 12px 24px; border: none; border-radius: 4px; cursor: pointer; font-size: 14px; text-decoration: none; }
        .authorize-btn { background: #4CAF50; color: white; flex: 1; }
        .authorize-btn:hover { background: #45a049; }
        .cancel-btn { background: #f5f5f5; color: #666; }
        .cancel-btn:hover { background: #e0e0e0; }
      </style>
    </head>
    <body>
      <div class="container">
        <h1>Authorize MCP Access</h1>
        <p class="user-info">Logged in as: #{html_escape(user.name || user.id)}</p>
        <div class="client-info">
          <span class="client-name">#{html_escape(client_name)}</span><span class="unverified">Unverified app</span>
          <p>wants to access your Semaphore account via MCP.</p>
          <p class="name-note">This name was provided by the app itself and is not verified by Semaphore. Any app can register under any name, including one that mentions Semaphore.</p>
        </div>
        <div class="redirect-info">
          <strong>After you authorize, access will be sent to:</strong>
          <span class="redirect-host">#{html_escape(redirect_host)}</span>
          #{redirect_note(redirect_kind)}
          <div class="redirect-uri">#{html_escape(validated_params.redirect_uri)}</div>
        </div>
        <div class="scope-info">
          <strong>If you authorize, this app can, as you and with your permissions:</strong>
          #{scope_items(validated_params.resource)}
        </div>
        <p class="trust-note">Only authorize apps you installed yourself and whose address above you recognize.</p>
        <form action="/mcp/oauth/grant-selection" method="post">
          <input type="hidden" name="client_id" value="#{html_escape(validated_params.client_id)}" />
          <input type="hidden" name="redirect_uri" value="#{html_escape(validated_params.redirect_uri)}" />
          <input type="hidden" name="code_challenge" value="#{html_escape(validated_params.code_challenge)}" />
          <input type="hidden" name="state" value="#{html_escape(validated_params.state || "")}" />
          <input type="hidden" name="scope" value="#{html_escape(validated_params.scope)}" />
          <input type="hidden" name="resource" value="#{html_escape(validated_params.resource || "")}" />
          <input type="hidden" name="_csrf_token" value="#{Plug.CSRFProtection.get_csrf_token()}" />
          <div class="buttons">
            <a class="cancel-btn" href="#{html_escape(Authorize.build_error_redirect(validated_params.redirect_uri, "access_denied", "User denied access", validated_params.state))}">Cancel</a>
            <button type="submit" class="authorize-btn">Authorize</button>
          </div>
        </form>
      </div>
    </body>
    </html>
    """

    # No framing (clickjacking on the Authorize button), no caching (the page
    # carries a CSRF token).
    conn
    |> put_resp_content_type("text/html")
    |> put_resp_header("x-frame-options", "DENY")
    |> put_resp_header("content-security-policy", "frame-ancestors 'none'")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(200, html_response)
  end

  defp redirect_note(:local),
    do: ~s(<p class="name-note">An app running on this computer.</p>)

  defp redirect_note(:remote),
    do: ~s(<p class="name-note">A server on the internet, run by the app's developer.</p>)

  defp redirect_note(:app),
    do:
      ~s(<p class="name-note">An app on this computer that opens links of this kind. Only authorize if you installed it yourself.</p>)

  defp redirect_note(:unusual),
    do:
      ~s(<p class="warning">This address contains unusual characters and may imitate a site you know. Do not authorize unless you are sure.</p>)

  # The access a grant gives: an MCP token for Semaphore's MCP server, or, for
  # one of semaphore.computer's MCP servers (RFC 8707 resource), a token for it.
  # Keep in line with the tools in mcp_server/pkg/tools.
  defp scope_items(resource) when is_binary(resource) do
    {host, _} = Consent.redirect_destination(resource)

    scope_list([
      "Create and control your Semaphore Computers and run commands on them, through #{host}.",
      access_duration()
    ])
  end

  defp scope_items(_resource) do
    scope_list([
      "Read your organizations, projects, workflows, pipelines, jobs, job logs, test results and artifacts.",
      "Run and rerun workflows and run tasks, which start pipelines.",
      "Act in every organization you belong to.",
      access_duration()
    ])
  end

  defp access_duration,
    do: "Keep this access for up to #{Consent.max_access_days()} days without asking you again."

  defp scope_list(items) do
    Enum.map_join(items, "\n", fn item ->
      ~s(<div class="scope-item">#{html_escape(item)}</div>)
    end)
  end

  defp render_grant_selection_form(conn) do
    # Fallback for direct access to grant-selection
    conn
    |> put_resp_content_type("text/html")
    |> send_resp(400, "Please start OAuth flow from /authorize endpoint")
  end

  defp handle_grant_selection(conn) do
    case get_authenticated_user(conn) do
      {:ok, user} ->
        do_handle_grant_selection(conn, user.id, conn.body_params)

      {:error, :not_authenticated} ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(
          401,
          Jason.encode!(%{error: "unauthorized", error_description: "User not authenticated"})
        )
    end
  end

  defp do_handle_grant_selection(conn, user_id, params) do
    client_id = params["client_id"]
    redirect_uri = params["redirect_uri"]
    code_challenge = params["code_challenge"]
    state = params["state"]
    resource = if Computers.mcp_resource?(params["resource"]), do: params["resource"]

    Logger.debug("[McpOAuth.Server] Grant selection: client=#{client_id}, user=#{user_id}")

    # Validate the client and redirect_uri again
    case McpOAuthClient.find_by_client_id(client_id) do
      {:ok, client} ->
        if McpOAuthClient.valid_redirect_uri?(client, redirect_uri) do
          # Generate authorization code
          code = McpOAuthAuthCode.generate_code()

          expires_at =
            DateTime.utc_now()
            |> DateTime.add(@auth_code_ttl_seconds, :second)
            |> DateTime.truncate(:second)

          auth_code_params = %{
            code: code,
            client_id: client_id,
            user_id: user_id,
            redirect_uri: redirect_uri,
            code_challenge: code_challenge,
            resource: resource,
            expires_at: expires_at
          }

          case McpOAuthAuthCode.create(auth_code_params) do
            {:ok, _auth_code} ->
              # Redirect back to client with authorization code
              success_url = Authorize.build_success_redirect(redirect_uri, code, state)

              conn
              |> put_resp_header("location", success_url)
              |> send_resp(302, "")

            {:error, reason} ->
              Logger.error("[McpOAuth.Server] Failed to create auth code: #{inspect(reason)}")

              error_url =
                Authorize.build_error_redirect(
                  redirect_uri,
                  "server_error",
                  "Failed to create authorization code",
                  state
                )

              conn
              |> put_resp_header("location", error_url)
              |> send_resp(302, "")
          end
        else
          conn
          |> put_resp_content_type("text/html")
          |> send_resp(400, "Invalid redirect_uri")
        end

      {:error, :not_found} ->
        conn
        |> put_resp_content_type("text/html")
        |> send_resp(400, "Invalid client_id")
    end
  end

  defp redirect_to_login(conn, validated_params) do
    # Build the return URL with all OAuth params so user comes back after login
    return_params =
      URI.encode_query(%{
        "client_id" => validated_params.client_id,
        "redirect_uri" => validated_params.redirect_uri,
        "code_challenge" => validated_params.code_challenge,
        "code_challenge_method" => "S256",
        "response_type" => "code",
        "scope" => validated_params.scope,
        "resource" => validated_params.resource || "",
        "state" => validated_params.state || ""
      })

    domain = Application.fetch_env!(:guard, :base_domain)
    return_url = "#{JWT.issuer()}/authorize?#{return_params}"
    login_url = "https://id.#{domain}/login?redirect_to=#{URI.encode_www_form(return_url)}"

    conn
    |> put_resp_header("location", login_url)
    |> send_resp(302, "")
  end

  defp html_escape(nil), do: ""

  defp html_escape(string) when is_binary(string) do
    string
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end
end
