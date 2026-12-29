defmodule PipelinesAPI.Metrics.Commands do
  @moduledoc "GET /metrics/commands"
  use Plug.Builder
  alias PipelinesAPI.Metrics.{Aggregate, Common}

  plug(:track_request_metrics)
  plug(:feature_enabled)
  plug(:authorize_project_param)
  plug(:respond)

  defdelegate track_request_metrics(conn, opts), to: Common
  defdelegate feature_enabled(conn, opts), to: Common
  defdelegate authorize_project_param(conn, opts), to: Common
  def respond(conn, _opts), do: Aggregate.respond(conn, :commands)
end
