defmodule Front.Clients.SuperjerryTest do
  use Front.TestCase

  import ExUnit.CaptureLog

  alias InternalApi.Plumber
  alias InternalApi.Superjerry.{FlakyTestDisruption, FlakyTestDisruptionsResponse}
  alias Support.Stubs.DB

  setup do
    Cacheman.clear(:front)
    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    endpoint = Application.fetch_env!(:front, :superjerry_grpc_endpoint)
    Application.put_env(:front, :superjerry_grpc_endpoint, "127.0.0.1:50052")

    on_exit(fn ->
      Application.put_env(:front, :superjerry_grpc_endpoint, endpoint)
      Support.Stubs.init()
    end)

    [job_id: DB.first(:jobs).id]
  end

  describe "flaky_test_disruptions/6" do
    test "keeps the order of the failures, also of those whose job is gone", %{job_id: job_id} do
      run_ids = Enum.map(1..34, fn _ -> UUID.uuid4() end) |> List.insert_at(17, job_id)

      assert {:ok, {disruptions, %{total_results: "35"}}} = flaky_test_disruptions(run_ids)
      assert Enum.map(disruptions, & &1.run_id) == run_ids
      assert for(%{url: url} <- disruptions, url != "", do: url) == ["/jobs/#{job_id}"]
    end

    test "keeps a failure whose pipeline is gone", %{job_id: job_id} do
      GrpcMock.stub(PipelineMock, :describe, Plumber.DescribeResponse.new())
      run_ids = [UUID.uuid4(), job_id, UUID.uuid4()]

      assert {:ok, {disruptions, _pagination}} = flaky_test_disruptions(run_ids)
      assert Enum.map(disruptions, &{&1.run_id, &1.url}) == Enum.map(run_ids, &{&1, ""})
    end

    test "keeps a failure whose workflow has no commit data", %{job_id: job_id} do
      DB.clear(:hooks)
      run_ids = [UUID.uuid4(), job_id, UUID.uuid4()]

      assert {:ok, {disruptions, _pagination}} = flaky_test_disruptions(run_ids)

      assert Enum.map(disruptions, &{&1.run_id, &1.url, &1.workflow_name}) == [
               {hd(run_ids), "", ""},
               {job_id, "/jobs/#{job_id}", ""},
               {List.last(run_ids), "", ""}
             ]
    end

    test "keeps a failure whose pipeline lookup fails, and logs its run", %{job_id: job_id} do
      GrpcMock.stub(PipelineMock, :describe, fn _, _ ->
        raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "unavailable"
      end)

      run_ids = [UUID.uuid4(), job_id, UUID.uuid4()]

      log =
        capture_log(fn ->
          assert {:ok, {disruptions, _pagination}} = flaky_test_disruptions(run_ids)
          assert Enum.map(disruptions, &{&1.run_id, &1.url}) == Enum.map(run_ids, &{&1, ""})
        end)

      assert log =~ job_id
    end

    test "returns an error when the service fails" do
      GrpcMock.stub(SuperjerryMock, :flaky_test_disruptions, fn _, _ ->
        raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "unavailable"
      end)

      assert {:error, "failed to fetch flaky test disruptions"} =
               Front.Clients.Superjerry.flaky_test_disruptions(
                 "org",
                 "project",
                 "t",
                 "1",
                 "20",
                 ""
               )
    end
  end

  defp flaky_test_disruptions(run_ids) do
    response =
      FlakyTestDisruptionsResponse.new(
        total_rows: length(run_ids),
        total_pages: 1,
        disruptions:
          Enum.map(run_ids, fn run_id ->
            FlakyTestDisruption.new(
              context: "main",
              hash: "a41c9e07",
              run_id: run_id,
              timestamp: Google.Protobuf.Timestamp.new(seconds: 1_764_600_000)
            )
          end)
      )

    GrpcMock.stub(SuperjerryMock, :flaky_test_disruptions, response)
    Front.Clients.Superjerry.flaky_test_disruptions("org", "project", "t", "1", "35", "")
  end
end
