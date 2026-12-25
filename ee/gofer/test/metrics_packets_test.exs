defmodule Gofer.MetricsPacketsTest do
  @moduledoc """
  The metrics as they are sent. Dashboards and alerts select them by these names and tags.
  """
  use ExUnit.Case

  alias Gofer.RBAC.{Client, Subject}
  alias InternalApi.Gofer.DeploymentTargets.DeploymentTargets.Stub
  alias InternalApi.Gofer.DeploymentTargets.{DescribeRequest, ListRequest}
  alias InternalApi.Gofer.{PipelineDoneRequest, Switch, VersionRequest}

  setup do
    {:ok, socket} = :gen_udp.open(8125, [:binary, active: false])
    on_exit(fn -> :gen_udp.close(socket) end)
    {:ok, channel} = GRPC.Stub.connect("localhost:50055")
    {:ok, socket: socket, channel: channel}
  end

  test "of the virtual machine have their name as one text", ctx do
    key = ["machine", ?.]
    Gofer.VmstatsWatchmanSink.collect(:gauge, [key, "proc_count"], 12)
    Gofer.VmstatsWatchmanSink.collect(:counter, [key, "io", ?., "bytes_in"], 0)
    Gofer.VmstatsWatchmanSink.collect(:timing, [key, "gc"], 3)

    assert received(ctx.socket, ~r/machine/, 3) == [
             "tagged.gofer.test.no_tag.no_tag.no_tag.machine.gc:3|ms",
             "tagged.gofer.test.no_tag.no_tag.no_tag.machine.io.bytes_in:0|c",
             "tagged.gofer.test.no_tag.no_tag.no_tag.machine.proc_count:12|g"
           ]
  end

  test "with other values are sent as printed", ctx do
    Watchman.submit("a", 1.5)
    Watchman.submit({"b", ["x"]}, nil)
    Watchman.submit({"c", [:x, "y", "z", "not sent"]}, -1, :count)

    assert received(ctx.socket, ~r/\.[abc]:/, 3) == [
             "tagged.gofer.test.no_tag.no_tag.no_tag.a:1.5|g",
             "tagged.gofer.test.x.no_tag.no_tag.b:|g",
             "tagged.gofer.test.x.y.z.c:-1|c"
           ]
  end

  test "of requests for deployment targets have the status as a tag", ctx do
    assert {:ok, _response} = Stub.list(ctx.channel, %ListRequest{project_id: UUID.uuid4()})
    assert {:error, %{status: 3}} = Stub.describe(ctx.channel, %DescribeRequest{})

    assert {:error, %{status: 5}} =
             Stub.describe(ctx.channel, %DescribeRequest{target_id: UUID.uuid4()})

    assert received(ctx.socket, ~r/deployment-targets|list_detailed/, 7) == [
             "tagged.gofer.test.InvalidArgument.no_tag.no_tag.Gofer.grpc.deployment-targets.describe:1|g",
             "tagged.gofer.test.NotFound.no_tag.no_tag.Gofer.grpc.deployment-targets.describe:1|g",
             "tagged.gofer.test.OK.no_tag.no_tag.Gofer.grpc.deployment-targets.list:1|g",
             "tagged.gofer.test.no_tag.no_tag.no_tag.Gofer.deployments.queries.list_detailed:_|ms",
             "tagged.gofer.test.no_tag.no_tag.no_tag.Gofer.grpc.deployment-targets.describe:_|ms",
             "tagged.gofer.test.no_tag.no_tag.no_tag.Gofer.grpc.deployment-targets.describe:_|ms",
             "tagged.gofer.test.no_tag.no_tag.no_tag.Gofer.grpc.deployment-targets.list:_|ms"
           ]
  end

  test "of requests about switches have the server as a tag", ctx do
    assert {:ok, _response} = Switch.Stub.version(ctx.channel, %VersionRequest{})

    assert {:ok, _response} =
             Switch.Stub.pipeline_done(ctx.channel, %PipelineDoneRequest{
               switch_id: "",
               result: "passed"
             })

    assert received(ctx.socket, ~r/pipeline_done/, 4) == [
             "tagged.gofer.test.Gofer-Grpc-Server.no_tag.no_tag.Gofer.pipeline_done:1|c",
             "tagged.gofer.test.Gofer-Grpc-Server.no_tag.no_tag.Gofer.pipeline_done:_|ms",
             "tagged.gofer.test.request.no_tag.no_tag.Gofer.action_pipeline_done:1|c",
             "tagged.gofer.test.response.failure.no_tag.Gofer.action_pipeline_done:1|c"
           ]
  end

  test "of calls to other services are sent for each answer", ctx do
    subject = %Subject{organization_id: "o", project_id: "p", triggerer: "u"}
    config = Application.get_env(:gofer, Client)
    Application.put_env(:gofer, Client, endpoint: "localhost:1", timeout: 100)
    on_exit(fn -> Application.put_env(:gofer, Client, config) end)

    assert {:error, _reason} = Client.check_roles(subject, ["r"])

    assert received(ctx.socket, ~r/check_roles/, 2) == [
             "tagged.gofer.test.no_tag.no_tag.no_tag.Gofer.deployments.rbac.check_roles.failure:1|c",
             "tagged.gofer.test.no_tag.no_tag.no_tag.Gofer.deployments.rbac.check_roles:_|ms"
           ]
  end

  # The first packets with these names in alphabetical order, and none after them. Durations are
  # left out. Processes of the service, also those of earlier tests, send others in between.
  defp received(socket, names, count) do
    packets = for _ <- 1..count, do: receive_packet(socket, names, 1_000)
    assert receive_packet(socket, names, 100) == nil
    packets |> Enum.map(&without_duration/1) |> Enum.sort()
  end

  defp receive_packet(socket, names, timeout) do
    case :gen_udp.recv(socket, 0, timeout) do
      {:ok, {_address, _port, packet}} ->
        if packet =~ names, do: packet, else: receive_packet(socket, names, timeout)

      {:error, :timeout} ->
        nil
    end
  end

  defp without_duration(packet) do
    if packet =~ ~r/no_tag\.machine/,
      do: packet,
      else: String.replace(packet, ~r/:\d+\|ms$/, ":_|ms")
  end
end
