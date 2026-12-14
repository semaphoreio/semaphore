defmodule Auth.EnsureIdentityHeaders do
  import Plug.Conn

  def init(options), do: options

  def call(conn, _opts) do
    register_before_send(conn, &ensure_identity_headers/1)
  end

  defp ensure_identity_headers(%{status: status} = conn) when status in 200..299 do
    case get_resp_header(conn, "x-semaphore-user-id") do
      [] ->
        conn
        |> default_header("x-semaphore-user-anonymous", "true")
        |> put_resp_header("x-semaphore-user-id", "")

      _ ->
        default_header(conn, "x-semaphore-user-anonymous", "false")
    end
  end

  defp ensure_identity_headers(conn), do: conn

  defp default_header(conn, name, value) do
    case get_resp_header(conn, name) do
      [] -> put_resp_header(conn, name, value)
      _ -> conn
    end
  end
end
