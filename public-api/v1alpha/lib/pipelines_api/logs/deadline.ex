defmodule PipelinesAPI.Logs.Deadline do
  @moduledoc """
  A wall-clock deadline for a whole log response.

  The loghub call has a deadline of its own, but this service only notices
  it the next time it reads from loghub. A client that stops reading blocks
  the request process while it writes: cowboy waits until the connection
  process has sent each chunk, and that send only gives up after the
  socket's send timeout (30s). A stalled client then holds its slot long
  past the loghub deadline, and when the send timeout closes the connection
  nothing is logged or counted.

  `run/3` starts a watchdog next to the request. At the deadline it logs,
  counts `get_logs.aborted`, and ends the response wherever the request
  process is blocked: on HTTP/1.1 it kills the connection, which takes the
  linked request process with it (cowboy would otherwise end the body
  cleanly), and otherwise it kills the request process, which makes cowboy
  reset the stream. Either way the client sees a failed transfer, and the
  limiter frees the slot when the request process goes down.

  The deadline is the loghub deadline plus a second, so a loghub that is too
  slow before the response starts is still answered with its own 503.
  """

  require Logger

  alias PipelinesAPI.Util.Metrics

  @grace_ms 1_000

  def timeout_ms do
    Application.get_env(:pipelines_api, :loghub_stream_timeout, 25_000) + @grace_ms
  end

  @doc """
  Runs `fun` in the calling process (the request process of `conn`) and
  returns its result, or ends the response if `fun` is still running after
  `timeout_ms/0`.

  `fun` gets a function that stops the deadline early, for when it is about
  to send a whole response that can't block on the client. Stopping it more
  than once is fine.
  """
  def run(conn, job_id, fun) do
    watchdog = start(self(), target(conn), job_id, timeout_ms())

    try do
      fun.(fn -> cancel(watchdog) end)
    after
      cancel(watchdog)
      Process.delete({__MODULE__, watchdog})
    end
  end

  # HTTP/1.1: the connection process owns the socket; killing it is what
  # stops cowboy from sending the final chunk.
  defp target(%Plug.Conn{adapter: {Plug.Cowboy.Conn, %{pid: pid, version: :"HTTP/1.1"}}}),
    do: pid

  defp target(_conn), do: self()

  defp start(request, target, job_id, timeout) do
    spawn_monitor(fn ->
      request_ref = Process.monitor(request)
      started = System.monotonic_time(:millisecond)

      receive do
        {:cancel, ^request} ->
          send(request, {:deadline_cancelled, self()})

        # The request ended without cancelling, e.g. cowboy killed it
        # because the client went away.
        {:DOWN, ^request_ref, :process, _, _} ->
          :ok
      after
        timeout ->
          elapsed = System.monotonic_time(:millisecond) - started

          Logger.error(
            "Log stream for #{job_id} cut at the #{timeout}ms response deadline after #{elapsed}ms"
          )

          Metrics.increment("PipelinesAPI.router", ["get_logs", "aborted"])
          Process.exit(target, :kill)
      end
    end)
  end

  # Synchronous, so a watchdog that was cancelled can't fire later and cut
  # the next response on the same keep-alive connection. If it already
  # fired, this process is going down.
  defp cancel(watchdog = {pid, ref}) do
    if Process.get({__MODULE__, watchdog}) != :cancelled do
      send(pid, {:cancel, self()})

      receive do
        {:deadline_cancelled, ^pid} -> :ok
        {:DOWN, ^ref, :process, ^pid, _} -> :ok
      end

      Process.demonitor(ref, [:flush])
      Process.put({__MODULE__, watchdog}, :cancelled)
    end

    :ok
  end
end
