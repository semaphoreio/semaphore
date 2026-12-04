defmodule Guard.McpOAuth.Register do
  @moduledoc """
  OAuth 2.0 Dynamic Client Registration (RFC 7591) for MCP OAuth.
  """

  require Logger

  alias Guard.Store.McpOAuthClient

  @doc """
  Registers a new OAuth client.

  ## Parameters
  - client_metadata: Map with client registration metadata
    - redirect_uris (required): List of redirect URIs
    - client_name (optional): Human-readable client name

  ## Returns
  - `{:ok, response}` with client credentials
  - `{:error, error_response}` on failure
  """
  @spec register(map()) :: {:ok, map()} | {:error, map()}
  def register(client_metadata) do
    with :ok <- validate_metadata(client_metadata),
         {:ok, client} <- create_client(client_metadata) do
      {:ok, build_response(client)}
    end
  end

  defp validate_metadata(metadata) do
    cond do
      !is_list(metadata["redirect_uris"]) || Enum.empty?(metadata["redirect_uris"]) ->
        {:error,
         error_response(
           "invalid_redirect_uri",
           "redirect_uris is required and must be a non-empty array"
         )}

      !Enum.all?(metadata["redirect_uris"], &valid_redirect_uri?/1) ->
        {:error, error_response("invalid_redirect_uri", "All redirect_uris must be valid URIs")}

      true ->
        :ok
    end
  end

  # Only RFC 3986 characters. A backslash, whitespace or control character
  # makes browsers and URI.parse disagree on the host (browsers read a backslash as
  # a slash in https URLs), so the host shown on the consent screen would not be where
  # the code goes. Userinfo is never needed in a redirect URI and only serves to
  # disguise the host.
  @rfc3986_chars ~r/\A[A-Za-z0-9\-._~:\/?#\[\]@!$&'()*+,;=%]+\z/

  # Private-use schemes (RFC 8252, section 7.1) must be reverse-DNS names the
  # app's developer controls, such as com.example.app. Single-word schemes are
  # mostly OS or app protocol handlers (ms-msdt, search-ms, smb, steam), which
  # the consent page must not launch, so only known native MCP clients that
  # predate the RFC rule are allowed by name.
  @known_native_schemes ~w(cursor)

  defp valid_redirect_uri?(uri) when is_binary(uri) do
    Regex.match?(@rfc3986_chars, uri) and valid_redirect_target?(URI.parse(uri))
  end

  defp valid_redirect_uri?(_), do: false

  defp valid_redirect_target?(%URI{userinfo: userinfo}) when userinfo != nil, do: false

  defp valid_redirect_target?(parsed) do
    case parsed do
      %URI{scheme: "https", host: host} when is_binary(host) and host != "" ->
        true

      %URI{scheme: "http", host: "localhost"} ->
        true

      %URI{scheme: "http", host: "127.0.0.1"} ->
        true

      %URI{scheme: scheme, fragment: nil} when is_binary(scheme) ->
        private_use_scheme?(scheme)

      _ ->
        false
    end
  end

  # Private-use URI schemes for native apps, such as
  # cursor://anysphere.cursor-mcp/oauth/callback or com.example.app:/cb.
  defp private_use_scheme?(scheme) do
    scheme = String.downcase(scheme)

    Regex.match?(~r/\A[a-z][a-z0-9+.\-]*\z/, scheme) and
      (String.contains?(scheme, ".") or scheme in @known_native_schemes)
  end

  defp create_client(metadata) do
    client_id = generate_client_id()

    params = %{
      client_id: client_id,
      client_name: metadata["client_name"],
      redirect_uris: metadata["redirect_uris"]
    }

    case McpOAuthClient.create(params) do
      {:ok, client} ->
        Logger.info("[McpOAuth.Register] Created client #{client_id}")
        {:ok, client}

      {:error, changeset} ->
        Logger.error("[McpOAuth.Register] Failed to create client: #{inspect(changeset)}")
        {:error, error_response("server_error", "Failed to create client")}
    end
  end

  defp generate_client_id do
    "mcp_" <> (:crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false))
  end

  defp build_response(client) do
    %{
      "client_id" => client.client_id,
      "client_name" => client.client_name,
      "redirect_uris" => client.redirect_uris,
      "grant_types" => ["authorization_code", "refresh_token"],
      "response_types" => ["code"],
      "token_endpoint_auth_method" => "none",
      "scope" => "mcp"
    }
  end

  defp error_response(error, description) do
    %{
      "error" => error,
      "error_description" => description
    }
  end
end
