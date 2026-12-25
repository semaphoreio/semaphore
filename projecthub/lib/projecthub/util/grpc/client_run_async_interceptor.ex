defmodule Projecthub.Util.GRPC.ClientRunAsyncInterceptor do
  @behaviour GRPC.Client.Interceptor

  @type opts :: [
          timeout: non_neg_integer()
        ]

  @spec init(opts()) :: opts()
  def init(opts) do
    opts
  end

  def call(stream, request, next, opts) do
    metadata = Logger.metadata()
    timeout = Keyword.get(opts, :timeout, :timer.seconds(30))

    Task.async(fn ->
      Logger.metadata(metadata)
      started_at = now()
      result = next.(stream, request)

      # The library gives up at the same moment and answers with an error. The exit of the caller
      # has to come first: what exits is tried again, what gets an error is not.
      if now() - started_at >= timeout, do: Process.sleep(1_000)

      result
    end)
    |> Task.await(timeout)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
