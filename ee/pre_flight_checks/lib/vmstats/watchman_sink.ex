defmodule VMStats.WatchmanSink do
  @moduledoc """
  vmstats sink for watchman
  """

  def collect(:gauge, key, value),
    do: submit(key, value, :gauge)

  def collect(:counter, key, value),
    do: submit(key, value, :count)

  def collect(:timing, key, value),
    do: submit(key, value, :timing)

  # vmstats builds a key as nested lists. Watchman takes a list for something else and would
  # drop the metric, so it gets the name as text.
  defp submit(key, value, type),
    do: key |> IO.iodata_to_binary() |> Watchman.submit(value, type)
end
