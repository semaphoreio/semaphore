defmodule PipelinesAPI.JobMetricsClient do
  @moduledoc """
  Calls the internal job metrics service over HTTP (`JOB_METRICS_API_URL`).

  The service has no authentication of its own: callers authorize first and
  always pass the org (and, for aggregates, the projects) they authorized.
  When the URL is not set the metrics routes do not exist in this deployment.
  """

  alias PipelinesAPI.Util.Metrics

  @connect_timeout 2_000
  @recv_timeout 10_000

  def url, do: System.get_env("JOB_METRICS_API_URL", "")

  def configured?, do: url() != ""

  @doc """
  GET `path` with `query` (a list of {key, value}). Returns
  `{:ok, status, body, retry_after}` for any HTTP answer, `{:error, reason}`
  when the service could not be reached.
  """
  def get(path, query) do
    Metrics.benchmark(__MODULE__, ["get"], fn ->
      full = url() <> path <> "?" <> URI.encode_query(query)

      case HTTPoison.get(full, [{"accept", "application/json"}],
             timeout: @connect_timeout,
             recv_timeout: @recv_timeout
           ) do
        {:ok, %HTTPoison.Response{status_code: status, body: body, headers: headers}} ->
          {:ok, status, body, retry_after(headers)}

        {:error, %HTTPoison.Error{reason: reason}} ->
          {:error, reason}
      end
    end)
  end

  defp retry_after(headers) do
    Enum.find_value(headers, "1", fn {k, v} ->
      if String.downcase(k) == "retry-after", do: v
    end)
  end
end
