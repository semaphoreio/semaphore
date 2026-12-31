defmodule RepositoryHub.TemporaryDirectory do
  @moduledoc """
  Private temporary directories that do not outlive the process using them.

  The gRPC server kills the process handling a request when the caller's deadline
  expires, and an `after` block does not run in a killed process. Each directory is
  therefore watched by a separate, unlinked process that removes it when its user
  goes down, whatever the reason.
  """

  @removal_attempts 10
  @removal_interval_ms 500

  @doc """
  Runs `fun` with the path of a new directory only the current user can access, and
  removes the directory afterwards, even when the calling process is killed.
  """
  @spec with_directory(String.t(), (Path.t() -> result)) :: result when result: any()
  def with_directory(prefix, fun) do
    suffix = 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    dir = Path.join(System.tmp_dir!(), "#{prefix}_#{suffix}")

    # The watcher has to be in place before anything is written to the directory.
    watcher = start_watcher(dir)

    try do
      File.mkdir!(dir)
      File.chmod!(dir, 0o700)

      fun.(dir)
    after
      File.rm_rf(dir)
      send(watcher, :done)
    end
  end

  defp start_watcher(dir) do
    user = self()

    spawn(fn ->
      ref = Process.monitor(user)

      receive do
        :done -> Process.demonitor(ref, [:flush])
        {:DOWN, ^ref, :process, ^user, _reason} -> remove(dir, @removal_attempts)
      end
    end)
  end

  # A command started by the killed process can still be writing to the directory,
  # which makes the removal fail half way.
  defp remove(dir, attempts) do
    case File.rm_rf(dir) do
      {:error, _reason, _path} when attempts > 1 ->
        Process.sleep(@removal_interval_ms)
        remove(dir, attempts - 1)

      _ ->
        :ok
    end
  end
end
