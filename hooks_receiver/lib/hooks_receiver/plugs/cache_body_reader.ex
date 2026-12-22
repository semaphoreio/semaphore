defmodule HooksReceiver.Plugs.CacheBodyReader do
  def read_body(conn, opts) do
    case Plug.Conn.read_body(conn, opts) do
      {:ok, body, conn} ->
        conn = update_in(conn.assigns[:raw_body], &[body | &1 || []])
        {:ok, body, conn}

      # The parser refuses the request when the body is longer than its limit.
      other ->
        other
    end
  end
end
