defmodule PublicAPI.Handlers.Spec do
  @moduledoc false
  use Plug.Builder

  alias OpenApiSpex.{OpenApi, Plug.PutApiSpec}

  plug(CORSPlug)
  plug(:render)

  def render(conn, _opts) do
    {spec, _operations} = PutApiSpec.get_spec_and_operation_lookup(conn)
    body = spec |> OpenApi.to_map() |> PublicAPI.ApiSpec.KeyOrder.apply() |> Jason.encode!()

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, body)
  end
end
