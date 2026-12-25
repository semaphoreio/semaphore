defmodule Projecthub.Util.GRPC.LogsTest do
  use Projecthub.DataCase

  import ExUnit.CaptureLog

  alias InternalApi.Projecthub.{DescribeManyRequest, RequestMeta}
  alias InternalApi.Projecthub.ProjectService.Stub
  alias Projecthub.RepositoryHubClient
  alias Support.RawService

  setup do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  test "of the calls to other services" do
    log =
      during({:error, 9, "Not possible"}, fn ->
        Logger.metadata(request_id: "abc")
        RepositoryHubClient.describe_many(%{project_ids: ["p"]})
      end)

    assert log =~ ~r/request_id=abc.* ❌ describe_many failed in \d+(ms|µs)/

    assert log =~
             ~r/request_id=abc.* ❌ describe_many %InternalApi.Repository.DescribeManyRequest\{.*project_ids: \["p"\]/

    assert log =~ ~r/request_id=abc.* ❌ describe_many %GRPC.RPCError\{.*message: "Not possible"/
    refute log =~ "__protobuf__"
  end

  test "of the calls to other services, when all is well" do
    log = during({:ok, ""}, fn -> RepositoryHubClient.describe_many(%{project_ids: ["p"]}) end)

    assert log =~ ~r/✅ describe_many in \d+(ms|µs)/
    assert log =~ ~r/✅ describe_many %InternalApi.Repository.DescribeManyResponse\{.*repositories: \[\]/
    refute log =~ "__protobuf__"
  end

  test "of the calls from other services" do
    log =
      during({:ok, ""}, fn ->
        {:ok, channel} = Support.Grpc.connect()
        metadata = %RequestMeta{org_id: Ecto.UUID.generate()}

        assert {:ok, _response} =
                 Stub.describe_many(channel, %DescribeManyRequest{metadata: metadata},
                   metadata: %{"x-semaphore-request-id" => "abc"}
                 )

        assert {:error, _crash} =
                 Stub.describe_many(channel, %DescribeManyRequest{}, metadata: %{"x-semaphore-request-id" => "def"})
      end)

    assert log =~ ~r/request_id=abc.* ✅ describe_many in \d+(ms|µs)/
    assert log =~ ~r/request_id=abc.* ✅ describe_many %InternalApi.Projecthub.DescribeManyResponse\{/
    assert log =~ ~r/request_id=def.* 🚨 describe_many \d+/
    assert log =~ ~r/request_id=def.* 🚨 describe_many .*grpc_server\.ex/s
    refute log =~ "__protobuf__"
  end

  defp during(answer, call) do
    RawService.use_address(:repositoryhub_grpc_endpoint, RawService.start(fn _name, _request -> answer end))

    # The process of the request can still be writing when the answer is there
    capture_log([metadata: [:request_id]], fn ->
      call.()
      Process.sleep(200)
    end)
  end
end
