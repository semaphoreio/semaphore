defmodule Ppl.Retention.Deleter.Worker do
  @moduledoc """
  Periodic worker that deletes expired pipeline records.

  ## Configuration

  Via application config:
    config :ppl, Ppl.Retention.Deleter.Worker,
      sleep_period_sec: 30,
      batch_size: 100

  ## Runtime Control

  - `pause/0` - pause deletions indefinitely
  - `pause_for/1` - pause for N milliseconds
  - `resume/0` - resume deletions
  - `status/0` - returns `:running` or `:paused`
  - `config/0` - returns current configuration
  - `update_config/1` - updates interval_ms and/or batch_size
  """

  use GenServer

  require Logger

  alias Ppl.Retention.Deleter.Queries
  alias Ppl.Retention.Deleter.State
  alias Ppl.Retention.Mode
  alias Ppl.Retention.StateAgent
  alias Ppl.Retention.Watermarks

  # A cursor skips the dead index entries left by earlier batches. It expires so
  # rows that ended up behind it (a rolled back claim) are found again.
  @cursor_ttl_ms 3_600_000

  def start_link(_opts \\ []) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  def pause do
    StateAgent.update_state(__MODULE__, &State.pause/1)
    Logger.info("[Retention] Deleter paused")
    :ok
  end

  def pause_for(ms) when is_integer(ms) and ms > 0 do
    StateAgent.update_state(__MODULE__, &State.pause_for(&1, ms))
    Logger.info("[Retention] Deleter paused for #{ms}ms")
    :ok
  end

  def resume do
    StateAgent.update_state(__MODULE__, &State.resume/1)
    Logger.info("[Retention] Deleter resumed")
    :ok
  end

  def status do
    case State.check_pause(StateAgent.get_state(__MODULE__)) do
      {:running, _} -> :running
      {:paused, _} -> :paused
    end
  end

  def paused? do
    case State.check_pause(StateAgent.get_state(__MODULE__)) do
      {:running, _} -> false
      {:paused, _} -> true
    end
  end

  def config, do: State.to_config(StateAgent.get_state(__MODULE__))

  def update_config(opts) do
    new_state = StateAgent.update_state(__MODULE__, &State.update(&1, opts))
    Logger.info("[Retention] Deleter config updated interval=#{new_state.interval_ms}ms batch=#{new_state.batch_size}")
    :ok
  end

  @impl true
  def init([]) do
    state = StateAgent.get_state(__MODULE__)
    Logger.info("[Retention] Deleter started interval=#{state.interval_ms}ms batch=#{state.batch_size}")
    schedule(state.interval_ms)
    {:ok, %{}}
  end

  @impl true
  def handle_info(:tick, cursors) do
    state = StateAgent.get_state(__MODULE__)
    cursors = run_if_not_paused(state, cursors)
    schedule(state.interval_ms)
    {:noreply, cursors}
  end

  defp run_if_not_paused(state, cursors) do
    case State.check_pause(state) do
      {:paused, _} ->
        cursors

      {:running, new_state} ->
        StateAgent.put_state(__MODULE__, new_state)
        delete_batch(new_state.batch_size)
        delete_before_watermarks(Mode.mode(), new_state.batch_size, cursors)
    end
  end

  @doc false
  def delete_before_watermarks(:mark, _batch_size, cursors), do: cursors

  def delete_before_watermarks(:watermark, batch_size, cursors) do
    Enum.reduce(Watermarks.effective(), cursors, fn {org_id, cutoff}, cursors ->
      {cursor, set_at} = fresh_cursor(cursors[org_id])

      case Queries.delete_before_cutoff(org_id, cutoff, batch_size, cursor) do
        {:ok, 0, _} ->
          cursors

        {:ok, count, next_cursor} ->
          Watchman.submit({"retention.deleted", []}, count, :count)
          Logger.info("[Retention] org=#{org_id} cutoff=#{cutoff} deleted=#{count}")
          Map.put(cursors, org_id, {next_cursor, set_at})

        {:error, reason} ->
          Logger.error("[Retention] org=#{org_id} watermark delete error: #{inspect(reason)}")
          cursors
      end
    end)
  end

  defp fresh_cursor({cursor, set_at}) do
    now = System.monotonic_time(:millisecond)
    if now - set_at < @cursor_ttl_ms, do: {cursor, set_at}, else: {nil, now}
  end

  defp fresh_cursor(nil), do: {nil, System.monotonic_time(:millisecond)}

  defp delete_batch(batch_size) do
    case Queries.delete_expired_batch(batch_size) do
      {:ok, 0} -> :ok
      {:ok, count} ->
        Watchman.submit({"retention.deleted", []}, count, :count)
        Logger.info("[Retention] deleted=#{count}")
      {:error, reason} ->
        Logger.error("[Retention] delete error: #{inspect(reason)}")
    end
  end

  defp schedule(interval_ms) do
    Process.send_after(self(), :tick, interval_ms)
  end
end
