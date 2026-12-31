defmodule PipelinesAPI.Logs.LimiterConfig.Test do
  # Reads config/runtime.exs with LOGS_MAX_CONCURRENT set, so it changes the
  # OS environment and can't run alongside other tests.
  use ExUnit.Case, async: false

  setup do
    previous = System.get_env("LOGS_MAX_CONCURRENT")

    on_exit(fn ->
      if previous,
        do: System.put_env("LOGS_MAX_CONCURRENT", previous),
        else: System.delete_env("LOGS_MAX_CONCURRENT")
    end)
  end

  defp logs_max_concurrent(value) do
    if value,
      do: System.put_env("LOGS_MAX_CONCURRENT", value),
      else: System.delete_env("LOGS_MAX_CONCURRENT")

    "config/runtime.exs"
    |> Config.Reader.read!(env: :test)
    |> get_in([:pipelines_api, :logs_max_concurrent])
  end

  test "the cap is 8 when LOGS_MAX_CONCURRENT is not set" do
    assert logs_max_concurrent(nil) == 8
  end

  test "LOGS_MAX_CONCURRENT sets the cap" do
    assert logs_max_concurrent("1") == 1
    assert logs_max_concurrent("12") == 12
  end

  test "a cap below 1 is refused at boot instead of turning every request into a 503" do
    assert_raise ArgumentError, ~r/LOGS_MAX_CONCURRENT must be at least 1, got 0/, fn ->
      logs_max_concurrent("0")
    end

    assert_raise ArgumentError, ~r/got -3/, fn -> logs_max_concurrent("-3") end
  end

  test "the limiter defaults to 8 when nothing is configured" do
    previous = Application.fetch_env!(:pipelines_api, :logs_max_concurrent)
    Application.delete_env(:pipelines_api, :logs_max_concurrent)
    on_exit(fn -> Application.put_env(:pipelines_api, :logs_max_concurrent, previous) end)

    assert {:ok, %{max: 8}} = PipelinesAPI.Logs.Limiter.init([])
  end
end
