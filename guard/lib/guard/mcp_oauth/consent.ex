defmodule Guard.McpOAuth.Consent do
  @moduledoc """
  What the MCP OAuth consent screen tells the user about the app asking for
  access.

  Every app that reaches the consent screen registered itself through Dynamic
  Client Registration (RFC 7591): its name is its own claim, never verified by
  Semaphore. The redirect host is where the authorization code is delivered,
  so it is what the user should check.
  """

  @max_name_length 60

  @doc """
  The app's self-reported name as shown to the user: without control or
  invisible formatting characters (e.g. bidirectional overrides) or blank
  filler letters (e.g. U+3164), trimmed, and
  cut to #{@max_name_length} characters. Falls back to the client_id when
  nothing is left.
  """
  @spec display_name(String.t() | nil, String.t()) :: String.t()
  def display_name(name, client_id) when is_binary(name) do
    if String.valid?(name) do
      name
      |> String.replace(~r/[\p{Cc}\p{Cf}\x{115F}\x{1160}\x{2800}\x{3164}\x{FFA0}]/u, "")
      |> String.trim()
      |> truncate()
      |> case do
        "" -> client_id
        clean -> clean
      end
    else
      client_id
    end
  end

  def display_name(_name, client_id), do: client_id

  @doc """
  Where the authorization code is sent, as `{shown, kind}`:
  - `:local` for loopback http(s) redirects (an app on the user's own computer),
  - `:remote` for an http(s) redirect to a plain host on the internet,
  - `:app` for a private-use scheme (RFC 8252, section 7.1) such as
    `cursor://...` or `com.example.app:/cb`: the app on this computer that
    handles `<scheme>:` links, shown as `"<scheme>:"`,
  - `:unusual` for anything that could make the shown host differ from where a
    browser goes: userinfo, a backslash, whitespace or control characters, or a
    host outside `[A-Za-z0-9.-]` (shown percent-encoded so a look-alike of a
    known domain cannot pass for it).

  Only the host (and a non-default port) is shown: userinfo such as
  `https://semaphoreci.com@attacker.example/` never appears as the host.
  """
  @spec redirect_destination(String.t() | nil) ::
          {String.t(), :local | :remote | :app | :unusual}
  def redirect_destination(redirect_uri) when is_binary(redirect_uri) do
    case URI.parse(redirect_uri) do
      %URI{scheme: scheme} = uri when scheme in ["http", "https"] ->
        web_destination(uri, redirect_uri)

      %URI{scheme: scheme} when is_binary(scheme) ->
        if scheme =~ ~r/\A[a-z][a-z0-9+.\-]*\z/ and not ambiguous?(redirect_uri),
          do: {scheme <> ":", :app},
          else: {"unknown", :unusual}

      _ ->
        {"unknown", :unusual}
    end
  end

  def redirect_destination(_), do: {"unknown", :unusual}

  @doc "How many days a grant lasts at most, through refresh tokens."
  @spec max_access_days() :: pos_integer()
  def max_access_days do
    max_age = Application.fetch_env!(:guard, :mcp_oauth_refresh_token_max_age_seconds)
    max(div(max_age, 86_400), 1)
  end

  defp web_destination(%URI{host: host}, _raw) when host in [nil, ""],
    do: {"unknown", :unusual}

  defp web_destination(%URI{host: host, userinfo: userinfo} = uri, raw) do
    cond do
      # No host can be trusted: URI.parse and the browser would pick different ones.
      ambiguous?(raw) ->
        {"unknown", :unusual}

      userinfo != nil or not plain_host?(host) ->
        {with_port(URI.encode(host, &URI.char_unreserved?/1), uri), :unusual}

      host in ["localhost", "127.0.0.1", "::1"] ->
        {with_port(host, uri), :local}

      true ->
        {with_port(host, uri), :remote}
    end
  end

  # Browsers (WHATWG URL) read a backslash as a slash in http(s) URLs while
  # URI.parse keeps it in the authority, so `https://evil.example\@host/` would
  # show `host` and deliver to evil.example. Whitespace and control characters
  # are stripped or rejected differently by different parsers.
  defp ambiguous?(raw), do: raw =~ ~r/[\\\s\x00-\x1f\x7f]/

  # A DNS name, or an IPv6 literal (URI.parse drops the brackets).
  defp plain_host?(host),
    do: host =~ ~r/\A[A-Za-z0-9.\-]+\z/ or host =~ ~r/\A[0-9A-Fa-f:.]+\z/

  defp with_port(host, %URI{scheme: scheme, port: port}) do
    host = if String.contains?(host, ":"), do: "[#{host}]", else: host
    if port in [nil, URI.default_port(scheme || "")], do: host, else: "#{host}:#{port}"
  end

  defp truncate(name) do
    if String.length(name) > @max_name_length do
      String.slice(name, 0, @max_name_length - 1) <> "…"
    else
      name
    end
  end
end
