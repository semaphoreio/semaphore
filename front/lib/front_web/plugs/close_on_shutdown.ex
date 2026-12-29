defmodule FrontWeb.Plugs.CloseOnShutdown do
  @moduledoc """
  Adds `connection: close` to every response once the application is stopping.

  On shutdown the endpoint stops accepting connections and waits for the open ones to
  end. A proxy keeps its connections open and reuses them, so without this header they
  would only end when that wait times out, and a request sent at that moment is lost.
  """

  @behaviour Plug

  @key {__MODULE__, :active?}

  @doc "Called when the application starts to stop."
  def activate, do: :persistent_term.put(@key, true)

  def deactivate, do: :persistent_term.erase(@key)

  @impl true
  def init(options), do: options

  @impl true
  def call(conn, _opts) do
    if :persistent_term.get(@key, false) do
      Plug.Conn.put_resp_header(conn, "connection", "close")
    else
      conn
    end
  end
end
