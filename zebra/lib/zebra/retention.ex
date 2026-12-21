defmodule Zebra.Retention do
  @moduledoc """
  Selects how the retention policy reaches the jobs table, from `RETENTION_MODE`.

  - `:mark` sets `expires_at` on every eligible job, the deleter removes expired jobs.
  - `:watermark` stores one cutoff per organization, the deleter removes jobs older
    than it. No job row is updated.
  """

  def mode do
    case Application.get_env(:zebra, :retention_mode) do
      "watermark" -> :watermark
      _ -> :mark
    end
  end
end
