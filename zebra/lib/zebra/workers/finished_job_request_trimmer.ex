defmodule Zebra.Workers.FinishedJobRequestTrimmer do
  @moduledoc """
  Reduces the stored request of jobs finished more than a cutoff ago (30
  days by default) to their SEMAPHORE_GIT_* env vars. It is the :request mode
  of Zebra.Workers.FinishedJobCleaner, with its own cursor, cutoff,
  throttling and start flag, so it can be rolled out and tuned separately
  from the credentials cleanup.
  """

  alias Zebra.Workers.FinishedJobCleaner

  def start_link, do: FinishedJobCleaner.start_link(__MODULE__, :request)
end
