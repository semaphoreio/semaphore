defmodule Gofer.VmstatsWatchmanSink do
  @moduledoc """
  Vmstats sink for watchman.
  """

  def collect(:gauge, key, value), do: submit(key, value, :gauge)

  def collect(:counter, key, value), do: submit(key, value, :count)

  def collect(:timing, key, value), do: submit(key, value, :timing)

  # Watchman takes a name as text, vmstats gives a list of its parts
  defp submit(key, value, type), do: key |> to_string() |> Watchman.submit(value, type)
end
