defmodule PreFlightChecks.MetricsTest do
  @moduledoc """
  Pins the names of the metrics, as they arrive at the port the service sends them to.
  """
  use ExUnit.Case, async: false

  import PreFlightChecks.Wire

  @service "tagged.pre_flight_checks.test.no_tag.no_tag.no_tag"
  @prefix "#{@service}.PFCHub"

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(PreFlightChecks.EctoRepo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

    # Metrics of an earlier test may still be on their way.
    :sys.get_state(Watchman.Server)
    {:ok, _socket} = :gen_udp.open(8125, [:binary, active: true, ip: {127, 0, 0, 1}])
    :ok
  end

  test "each request sends its duration and whether it succeeded" do
    checks = string(5, string(1, string(1, "a")))

    for {method, request, name, result} <- [
          {"Describe", string(2, "unknown"), "describe", "success"},
          {"Describe", "", "describe", "failure"},
          {"Apply", string(2, "org") <> string(4, "r") <> checks, "apply", "success"},
          {"Apply", string(2, "org") <> string(4, "r"), "apply", "failure"},
          {"Destroy", string(2, "org") <> string(4, "r"), "destroy", "success"},
          {"Destroy", "", "destroy", "failure"}
        ] do
      call(method, request)
      assert packet() =~ ~r/^#{Regex.escape("#{@prefix}.#{name}")}:\d+\|ms$/
      assert packet() == "#{@prefix}.#{name}.#{result}:1|c"
    end
  end

  test "the state of the VM is sent under the same names" do
    options = [Application.fetch_env!(:vmstats, :sink), ~c"vmstats", [interval: 50]]
    start_supervised!(%{id: :vmstats, start: {:vmstats_server, :start_link, options}})

    for {name, type} <- [
          {"proc_count", "g"},
          {"messages_in_queues", "g"},
          {"vm_uptime", "ms"},
          {"memory.total", "g"},
          {"io.bytes_in", "c"},
          {"gc.count", "c"},
          {"reductions", "c"},
          {"scheduler_wall_time.1.active", "ms"}
        ] do
      assert vm_packet(name) =~ ~r/^#{Regex.escape("#{@service}.vmstats.#{name}")}:\d+\|#{type}$/
    end
  end

  defp vm_packet(name) do
    assert_receive {:udp, _socket, _ip, _port, packet}, 1_000
    if packet =~ ".vmstats.#{name}:", do: packet, else: vm_packet(name)
  end

  # The state of the VM is sent to the same port every ten seconds.
  defp packet do
    assert_receive {:udp, _socket, _ip, _port, packet}, 1_000
    if packet =~ "PFCHub", do: packet, else: packet()
  end
end
