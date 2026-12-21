defmodule Ppl.Retention.Mode do
  @moduledoc """
  Selects how the retention policy reaches pipeline_requests, from `RETENTION_MODE`.

  - `:mark` sets `expires_at` on every eligible row, the deleter removes expired rows.
  - `:watermark` stores one cutoff per organization, the deleter removes rows older
    than it. No pipeline request is updated.
  """

  def mode do
    case Application.get_env(:ppl, :retention_mode) do
      "watermark" -> :watermark
      _ -> :mark
    end
  end
end
