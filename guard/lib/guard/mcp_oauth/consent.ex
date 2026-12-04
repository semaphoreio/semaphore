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
  invisible formatting characters (e.g. bidirectional overrides), trimmed, and
  cut to #{@max_name_length} characters. Falls back to the client_id when
  nothing is left.
  """
  @spec display_name(String.t() | nil, String.t()) :: String.t()
  def display_name(name, client_id) when is_binary(name) do
    if String.valid?(name) do
      name
      |> String.replace(~r/[\p{Cc}\p{Cf}]/u, "")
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
  Where the authorization code is sent, as `{host, kind}`:
  - `:local` for loopback redirects (an app on the user's own computer),
  - `:remote` for an ASCII host on the internet,
  - `:unusual` for a host with non-ASCII characters, shown percent-encoded so a
    look-alike of a known domain cannot pass for it.

  Only the host (and a non-default port) is shown: userinfo such as
  `https://semaphoreci.com@attacker.example/` never appears as the host.
  """
  @spec redirect_destination(String.t() | nil) :: {String.t(), :local | :remote | :unusual}
  def redirect_destination(redirect_uri) when is_binary(redirect_uri) do
    case URI.parse(redirect_uri) do
      %URI{host: host} = uri when is_binary(host) and host != "" ->
        destination(uri)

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

  defp destination(%URI{host: host} = uri) when host in ["localhost", "127.0.0.1", "::1"] do
    {with_port(host, uri), :local}
  end

  defp destination(%URI{host: host} = uri) do
    if ascii_host?(host) do
      {with_port(host, uri), :remote}
    else
      {with_port(URI.encode(host), uri), :unusual}
    end
  end

  defp ascii_host?(host), do: host =~ ~r/\A[\x21-\x7e]+\z/

  defp with_port(host, %URI{scheme: scheme, port: port}) do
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
