defmodule Front.JobMetrics do
  @moduledoc """
  Job resource metrics for the job page "Resources" tab and the workflow page side bar.

  Data comes from the job metrics service (internal HTTP API, `JOB_METRICS_API_URL`):
  the job's sampled resources and command events, live while the job runs and archived
  after it finishes. Front strips everything that is not meant for the job page
  (`strip/1`, a whitelist), then runs the per-command analysis on the stripped entries.

  The feature is available only when the service URL is configured AND the
  `job_resource_metrics` feature is enabled for the organization. With either missing,
  nothing is rendered and the service is never called.
  """

  require Logger

  alias Front.JobMetrics.Analysis

  @feature :job_resource_metrics

  # Whitelist per entry type. Anything not listed (including unknown types) is dropped.
  @keep %{
    "meta" => ~w(type t ncpu mem_total),
    "s" => ~w(type t ci cpu mem dr dw dro dwo rx tx rxp txp),
    "cmd_started" => ~w(type t ci text),
    "cmd_finished" => ~w(type t ci exit dur_ms),
    "job_finished" => ~w(type t)
  }

  @history_job_keys ~w(runs dur_p50_s cpu_p95_p90 mem_ratio_max)
  @history_cmd_keys ~w(runs dur_p50_ms dur_p90_ms rx_avg rx_cv)

  @timeout 10_000

  def feature, do: @feature

  @doc "Base URL of the job metrics service, nil when not configured."
  def service_url do
    case Application.get_env(:front, :job_metrics_url) do
      url when is_binary(url) and url != "" -> String.trim_trailing(url, "/")
      _ -> nil
    end
  end

  @doc "True only when the service is configured and the feature is enabled for the organization."
  def enabled?(org_id) when is_binary(org_id) and org_id != "" do
    service_url() != nil and FeatureProvider.feature_enabled?(@feature, param: org_id)
  end

  def enabled?(_), do: false

  @doc """
  True when the Resources tab and the side bar are shown to this viewer: the feature is
  enabled and the viewer has project.view, which every resources route requires.
  """
  def visible?(%Plug.Conn{assigns: assigns}) do
    permissions = assigns[:permissions] || %{}
    permissions["project.view"] == true and enabled?(assigns[:organization_id])
  end

  # Reads are paged by the service (about 1 MiB each, `more: true` until caught up).
  # A finished job is read with `points`: the service returns the whole series folded into
  # that many time buckets in one response. If the service answers in pages anyway, front reads
  # at most @max_finished_pages and marks the result partial. A running job is never followed
  # here: the first page goes to the browser, which follows `more` itself.
  @points 600
  @max_finished_pages 8
  @deadline_ms 15_000

  @doc """
  Fetches the job's metrics for the given organization.

  Returns `{:ok, %{state: "running" | "finished", entries: stripped, cursor: string | nil,
  more: boolean, partial: boolean, rollups: map, history: map | nil}}`,
  `{:error, :not_found}` or `{:error, :unavailable}`. A response for another organization or
  job is treated as not found.

  Without `since:` it reads the first page, and for a finished job the downsampled series
  (`partial: true` when only part of it could be read within the time limit). With `since:`
  (a cursor from a previous response) it returns one page of newer entries; `more: true` means
  more are ready to be read right away.
  """
  def fetch(org_id, job_id, opts \\ []) do
    deadline = now_ms() + Keyword.get(opts, :deadline_ms, @deadline_ms)

    case Keyword.get(opts, :since) do
      nil -> fetch_first(org_id, job_id, deadline)
      since -> fetch_page(org_id, job_id, [since: since], deadline)
    end
  end

  defp fetch_first(org_id, job_id, deadline) do
    case fetch_page(org_id, job_id, [points: @points], deadline) do
      {:ok, %{state: "finished", more: true} = first} ->
        follow(org_id, job_id, first, [first.entries], 1, deadline)

      other ->
        other
    end
  end

  defp follow(org_id, job_id, %{more: true, cursor: c} = page, acc, n, deadline)
       when is_binary(c) and n < @max_finished_pages do
    case fetch_page(org_id, job_id, [since: c], deadline) do
      {:ok, next} ->
        next = %{next | history: page.history, rollups: merge_rollups(page.rollups, next.rollups)}
        follow(org_id, job_id, next, [next.entries | acc], n + 1, deadline)

      _error ->
        done(%{page | more: false}, acc, true)
    end
  end

  defp follow(_org_id, _job_id, page, acc, _n, _deadline), do: done(page, acc, page.more)

  defp done(page, acc, partial) do
    {:ok,
     %{page | entries: acc |> Enum.reverse() |> Enum.concat(), partial: partial or page.partial}}
  end

  defp merge_rollups(a, b), do: if(b.job == %{} and b.commands == [], do: a, else: b)

  defp fetch_page(org_id, job_id, params, deadline) do
    since = params[:since]
    timeout = min(@timeout, deadline - now_ms())

    with url when is_binary(url) <- service_url(),
         true <- valid_id?(org_id) and valid_id?(job_id),
         true <- is_nil(since) or valid_cursor?(since),
         true <- timeout > 0 do
      query =
        [org_id: org_id, since: since, points: params[:points]]
        |> Enum.reject(fn {_k, v} -> is_nil(v) end)
        |> URI.encode_query()

      "#{url}/internal/v1/jobs/#{job_id}/metrics?#{query}"
      |> HTTPoison.get([{"accept", "application/json"}], recv_timeout: timeout, timeout: timeout)
      |> handle_response(org_id, job_id)
    else
      _ -> {:error, :unavailable}
    end
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  defp handle_response({:ok, %{status_code: 200, body: body}}, org_id, job_id) do
    case Jason.decode(body) do
      {:ok, resp = %{"org_id" => ^org_id, "job_id" => ^job_id, "entries" => entries}}
      when is_list(entries) ->
        {:ok,
         %{
           state: if(resp["state"] == "running", do: "running", else: "finished"),
           entries: strip(entries),
           cursor: cursor(resp["cursor"]),
           more: resp["more"] == true,
           partial: false,
           rollups: rollups(resp),
           history: sanitize_history(resp["history"])
         }}

      {:ok, %{"org_id" => other_org, "job_id" => other_job}}
      when other_org != org_id or other_job != job_id ->
        Logger.warning("[JobMetrics] response does not match the requested job, ignored")
        {:error, :not_found}

      _ ->
        {:error, :unavailable}
    end
  end

  defp handle_response({:ok, %{status_code: 404}}, _org_id, _job_id), do: {:error, :not_found}

  defp handle_response(other, _org_id, job_id) do
    Logger.info("[JobMetrics] metrics for job #{job_id} unavailable: #{inspect(status(other))}")
    {:error, :unavailable}
  end

  defp status({:ok, %{status_code: code}}), do: code
  defp status({:error, %{reason: reason}}), do: reason
  defp status(other), do: other

  @doc "A cursor is opaque but short and plain: letters, digits and . _ : -"
  def valid_cursor?(c) when is_binary(c), do: Regex.match?(~r/\A[0-9A-Za-z._:-]{1,64}\z/, c)
  def valid_cursor?(_), do: false

  defp cursor(c), do: if(valid_cursor?(c), do: c)

  defp valid_id?(id) when is_binary(id), do: Regex.match?(~r/\A[0-9a-zA-Z-]{1,64}\z/, id)
  defp valid_id?(_), do: false

  @doc "Keeps only whitelisted entry types and fields."
  def strip(entries) when is_list(entries) do
    Enum.flat_map(entries, fn
      %{"type" => type} = entry ->
        case Map.fetch(@keep, type) do
          {:ok, keys} -> [entry |> Map.take(keys) |> Map.filter(&typed?/1)]
          :error -> []
        end

      _ ->
        []
    end)
  end

  def strip(_), do: []

  # Text fields must be strings, everything else a number; anything else is dropped.
  defp typed?({key, value}) when key in ["type", "text"], do: is_binary(value)
  defp typed?({_key, value}), do: is_number(value)

  @job_rollup_keys ~w(ncpu mem_total_bytes cpu_p50 cpu_p95 cpu_core_s mem_max_bytes mem_max_ratio
                      disk_read_bytes disk_write_bytes rx_bytes tx_bytes)
  @command_rollup_keys ~w(idx duration_ms cpu_avg cpu_p95 mem_max_bytes disk_read_bytes disk_write_bytes
                          rx_bytes tx_bytes)

  # Totals the service computed from every sample (numbers only), used over the downsampled series.
  defp rollups(resp) do
    job =
      if is_map(resp["job"]), do: take_map(resp["job"]["resources"], @job_rollup_keys), else: %{}

    commands =
      case resp["commands"] do
        list when is_list(list) ->
          list
          |> Enum.map(&take_map(&1, @command_rollup_keys))
          |> Enum.filter(&is_integer(&1["idx"]))

        _ ->
          []
      end

    %{job: job, commands: commands}
  end

  defp sanitize_history(h = %{}) do
    commands =
      case h["commands"] do
        cmds = %{} ->
          Map.new(cmds, fn {k, v} -> {to_string(k), take_map(v, @history_cmd_keys)} end)

        _ ->
          %{}
      end

    %{
      "jobs" => take_map(h["jobs"], @history_job_keys),
      "commands" => commands,
      "window_days" => if(is_number(h["window_days"]), do: h["window_days"])
    }
  end

  defp sanitize_history(_), do: nil

  defp take_map(m = %{}, keys),
    do: m |> Map.take(keys) |> Map.filter(fn {_k, v} -> is_number(v) end)

  defp take_map(_, _keys), do: %{}

  @doc """
  Analysis of a fetched job. `job` is the front job model: machine type, timeline and
  state come from it, never from the metrics.
  """
  def analyze(fetched = %{entries: entries, history: history, state: state}, job) do
    ctx = Map.put(job_context(job, state), :rollups, Map.get(fetched, :rollups))

    entries
    |> Analysis.run(ctx, history)
    |> Map.put(:truncated, Map.get(fetched, :partial, false))
  end

  defp job_context(job, state) do
    timeline = Map.get(job, :timeline) || %{}

    %{
      machine_type: Map.get(job, :machine_type),
      started_ms: ms(timeline[:started_at]),
      finished_ms: ms(timeline[:finished_at]),
      result: result(Map.get(job, :state)),
      running: state == "running"
    }
  end

  defp ms(s) when is_integer(s) and s > 0, do: s * 1000
  defp ms(_), do: nil

  defp result(state) when state in ["passed", "failed", "stopped"], do: state
  defp result(_), do: nil

  defdelegate summary(analysis), to: Analysis
  defdelegate badge(analysis), to: Analysis
end
