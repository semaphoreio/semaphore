defmodule Badges.MetricsTest do
  @moduledoc """
  Dashboards and alerts read the metrics by these names.
  """

  use ExUnit.Case

  alias Support.{Backend, Http}

  setup_all do
    start_supervised!(Http.server())

    :ok
  end

  setup do
    Cachex.reset(:badges_cache)
    Backend.stub_project()
    Backend.stub_pipeline()

    {:ok, socket} = :gen_udp.open(8125, [:binary, active: true])
    on_exit(fn -> :gen_udp.close(socket) end)
    skip_packets_of_earlier_tests()
  end

  test "badge sends the durations of the request and of both calls" do
    Http.get("/badges/testproject.svg")

    assert metrics(3) == [
             "fetch_pipeline.duration",
             "fetch_project.duration",
             "http.default_branch"
           ]
  end

  test "badge from the cache sends only the duration of the request" do
    Http.get("/badges/testproject/branches/a.svg")
    assert metrics(3) == ["fetch_pipeline.duration", "fetch_project.duration", "http.branch"]

    Http.get("/badges/testproject/branches/a.svg")
    assert metrics(1) == ["http.branch"]
  end

  # Waits for the expected number of packets, and for one more that must not come.
  defp metrics(expected) do
    packets = for _ <- 1..expected, do: receive_packet(2_000)
    assert receive_packet(100) == nil

    packets
    |> Enum.map(fn packet ->
      assert [_, name] =
               Regex.run(~r/^tagged\.badges\.\w+\.no_tag\.no_tag\.no_tag\.(\S+):\d+\|ms$/, packet)

      name
    end)
    |> Enum.sort()
  end

  defp skip_packets_of_earlier_tests do
    if receive_packet(50), do: skip_packets_of_earlier_tests(), else: :ok
  end

  defp receive_packet(timeout) do
    receive do
      {:udp, _socket, _address, _port, packet} -> packet
    after
      timeout -> nil
    end
  end
end
