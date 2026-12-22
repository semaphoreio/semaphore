defmodule Badges.Api do
  use Plug.Router

  use Plug.ErrorHandler

  plug(Badges.RequestLogger)
  plug(:check_path)
  plug(:match)
  plug(:dispatch)

  get "/is_alive" do
    send_resp(conn, 200, "OK")
  end

  get "badges/:project_name/branches/*branch_name" do
    Watchman.benchmark("http.branch", fn ->
      branch_name = branch_name |> Enum.join("/")

      if String.ends_with?(branch_name, ".svg") do
        branch_name = branch_name |> String.replace_suffix(".svg", "")

        render_badge(conn, project_name, branch_name)
      else
        render404(conn, "Badge not found")
      end
    end)
  end

  get "badges/:project_name" do
    Watchman.benchmark("http.default_branch", fn ->
      if String.ends_with?(project_name, ".svg") do
        branch_name = "master"
        project_name = project_name |> String.replace_suffix(".svg", "")

        render_badge(conn, project_name, branch_name)
      else
        render404(conn, "Badge not found")
      end
    end)
  end

  match _ do
    render404(conn, "Badge not found")
  end

  # Sentry.Plug defines this function as private, and plug calls it from outside.
  @impl Plug.ErrorHandler
  def handle_errors(conn, %{kind: kind, reason: reason, stack: stack}) do
    request =
      conn
      |> Plug.Conn.fetch_query_params(validate_utf8: false)
      |> Sentry.Plug.build_request_interface_data([])

    Sentry.capture_exception(Exception.normalize(kind, reason, stack),
      stacktrace: stack,
      request: request,
      event_source: :plug,
      error_type: kind
    )
  end

  # sobelow_skip ["XSS.SendResp"]
  defp render_badge(conn, project, branch) do
    check_percent_codes!(conn.query_string)
    conn = Plug.Conn.fetch_query_params(conn, validate_utf8: false)

    org_id = conn |> Plug.Conn.get_req_header("x-semaphore-org-id") |> hd()
    project_id = param(conn, "key")
    style = param(conn, "style") || "semaphore"

    Sentry.Context.set_extra_context(%{
      org_id: org_id,
      project_id: project_id,
      style: style,
      project: inspect(project),
      branch: inspect(branch)
    })

    case fetch_variant(org_id, project, branch, project_id) do
      {:ok, variant} ->
        case Badges.Svg.render(variant, style) do
          {:ok, badge} ->
            conn
            |> put_resp_content_type("image/svg+xml")
            |> send_resp(200, badge)

          {:error, :badge_not_found} ->
            render404(conn, "Badge not found")
        end

      {:error, :project_not_found} ->
        render404(
          conn,
          "Project not found - for private projects check: https://docs.semaphoreci.com/article/166-status-badges#private-projects-on-semaphore"
        )

      _ ->
        render404(conn, "Badge not found")
    end
  end

  defp fetch_variant(org_id, project, branch, project_id) do
    Badges.Cache.fetch!(["badge", org_id, project, branch, project_id], :timer.seconds(5), fn ->
      case Badges.Badge.variant(org_id, project, branch, project_id) do
        {:ok, badge} -> {:commit, {:ok, badge}}
        {:error, error} -> {:ignore, {:error, error}}
      end
    end)
  end

  defp check_path(conn, _opts) do
    Enum.each(conn.path_info, &check_percent_codes!/1)

    conn
  end

  # A URL with a malformed percent code names nothing, so it is refused, whether or
  # not URI.decode/1 accepts it.
  defp check_percent_codes!(text) do
    if text =~ ~r/%(?![0-9A-Fa-f]{2})/ do
      raise ArgumentError, "malformed URI #{inspect(text)}"
    end
  end

  # "?style" has no value and means the default, "?style=" has an empty one.
  defp param(conn, name) do
    last =
      conn.query_string
      |> String.split("&")
      |> Enum.filter(&(hd(String.split(&1, "=")) == name))
      |> List.last()

    if last == name, do: nil, else: conn.params[name]
  end

  defp render404(conn, message) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(404, message)
  end
end
