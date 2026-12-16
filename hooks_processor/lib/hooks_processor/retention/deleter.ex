defmodule HooksProcessor.Retention.Deleter do
  @moduledoc """
  Periodically deletes a batch of expired hooks.
  """

  use GenServer

  require Logger

  alias HooksProcessor.Retention.Queries

  def start_link(_params) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  def init(_params) do
    config = Application.fetch_env!(:hooks_processor, __MODULE__)

    state = %{
      batch_size: Keyword.fetch!(config, :batch_size),
      sleep_ms: Keyword.fetch!(config, :sleep_period_sec) * 1_000
    }

    Process.send_after(self(), :tick, state.sleep_ms)

    {:ok, state}
  end

  def handle_info(:tick, state) do
    delete_batch(state.batch_size)
    Process.send_after(self(), :tick, state.sleep_ms)

    {:noreply, state}
  end

  def delete_batch(batch_size) do
    case Queries.delete_expired_batch(batch_size) do
      {:ok, {0, 0}} ->
        :ok

      {:ok, {deleted, postponed}} ->
        Watchman.submit("retention.hooks_deleted", deleted, :count)
        Watchman.submit("retention.hooks_postponed", postponed, :count)
        Logger.info("[Retention] hooks deleted=#{deleted} postponed=#{postponed}")

      {:error, reason} ->
        Logger.error("[Retention] hooks delete error: #{inspect(reason)}")
    end
  end
end
