defmodule Badges.GrpcTest do
  @moduledoc """
  The two services that badges come from: the bytes on the wire, which older and newer
  versions of them must be able to read, and what a client gets when they fail.
  """

  use ExUnit.Case

  import ExUnit.CaptureLog

  alias InternalApi.Plumber.{ListKeysetRequest, ListKeysetResponse}
  alias InternalApi.Projecthub.{DescribeRequest, DescribeResponse}
  alias Support.{Backend, Http}

  @project_id "11111111-2222-3333-4444-555555555555"

  setup_all do
    start_supervised!(Http.server())

    :ok
  end

  setup do
    endpoints =
      for name <- [:projecthub_grpc_endpoint, :plumber_grpc_endpoint] do
        {name, Application.fetch_env!(:badges, name)}
      end

    on_exit(fn ->
      for {name, endpoint} <- endpoints, do: Application.put_env(:badges, name, endpoint)
    end)

    Cachex.reset(:badges_cache)
    Backend.stub_project(id: @project_id)
    Backend.stub_pipeline()

    :ok
  end

  describe "bytes on the wire" do
    test "of the request for a project" do
      Http.get("/badges/testproject.svg", headers: ["x-semaphore-org-id: org"])

      assert_received {:describe, request, bytes}
      assert hex(bytes) == "0a0522036f72671a0b7465737470726f6a656374"
      assert DescribeRequest.decode(bytes) == request
    end

    test "of the request for a pipeline" do
      Http.get("/badges/testproject/branches/a%2Fb.svg")

      assert_received {:list_keyset, request, bytes}

      assert hex(bytes) ==
               "08012a24" <>
                 hex(@project_id) <>
                 "3218" <> hex(".semaphore/semaphore.yml") <> "6203" <> hex("a/b") <> "6a0100"

      assert ListKeysetRequest.decode(bytes) == request
      assert request.git_ref_types == [:BRANCH]
    end

    test "of an answer with a project" do
      response = decode(DescribeResponse, "project_response")

      assert response.metadata.status.code == :OK
      assert response.project.metadata.id == @project_id
      assert response.project.metadata.name == "testproject"
      assert response.project.spec.public
      assert response.project.spec.visibility == :PRIVATE
      assert response.project.spec.repository.pipeline_file == ".semaphore/semaphore.yml"
      assert response.project.spec.repository.run_on == [:TAGS, :FORKED_PULL_REQUESTS]
      assert response.project.spec.repository.whitelist.tags == ["/v.*/", "foo"]
      assert response.project.spec.repository.status == nil
      assert response.project.status == nil
    end

    test "of an answer with a pipeline" do
      response = decode(ListKeysetResponse, "pipeline_response")

      assert response.next_page_token == "n"
      assert response.previous_page_token == ""
      assert [pipeline] = response.pipelines
      assert pipeline.state == :DONE
      assert pipeline.result == :PASSED
      assert pipeline.result_reason == :TEST
      assert pipeline.branch_name == "master"
      assert {pipeline.created_at.seconds, pipeline.created_at.nanos} == {1_522_754_000, 0}
      assert {pipeline.pending_at.seconds, pipeline.pending_at.nanos} == {0, 0}
      assert pipeline.triggerer == nil
      assert pipeline.with_after_task == false
    end

    test "of a number that the enum does not have is kept" do
      assert %{pipelines: [pipeline]} =
               ListKeysetResponse.decode(<<10, 6, 96, 77, 104, 88, 112, 1>>)

      assert {pipeline.state, pipeline.result, pipeline.result_reason} == {77, 88, :MALFORMED}
    end
  end

  describe "error of a service" do
    test "that has the project gets a 404, and the next request asks again" do
      capture_log(fn ->
        for status <- [:unavailable, :internal, :deadline_exceeded, :not_found, :unauthenticated] do
          Backend.fail(ProjectMock, status)
          assert %{status: 404, body: "Badge not found"} = Http.get("/badges/testproject.svg")
          assert_received {:describe, _, _}
          refute_received {:list_keyset, _, _}
        end
      end)

      Backend.stub_project()
      assert Http.get("/badges/testproject.svg") == badge("passed")
    end

    test "that has the pipelines gets the unknown badge" do
      capture_log(fn ->
        for {status, index} <- Enum.with_index([:unavailable, :internal, :not_found]) do
          Backend.fail(PipelineMock, status)
          assert Http.get("/badges/testproject/branches/#{index}.svg") == badge("unknown")
          assert_received {:list_keyset, _, _}
        end
      end)
    end

    test "that has the pipelines is not remembered for the pipeline" do
      Backend.fail(PipelineMock, :unavailable)
      capture_log(fn -> assert Http.get("/badges/testproject.svg") == badge("unknown") end)

      Backend.stub_pipeline()
      # Another key makes another entry for the badge, but not for the pipeline.
      assert Http.get("/badges/testproject.svg?key=1") == badge("passed")
    end
  end

  test "service that can't be reached gets a 404 after 5 seconds" do
    processes = length(Process.list())

    capture_log(fn ->
      unreachable(:plumber_grpc_endpoint)
      pipeline = Task.async(fn -> timed_get("/badges/one.svg") end)
      assert_receive {:describe, _, _}, 5_000

      unreachable(:projecthub_grpc_endpoint)
      project = Task.async(fn -> timed_get("/badges/two.svg") end)

      for task <- [pipeline, project] do
        {duration, response} = Task.await(task, 20_000)

        assert %{status: 404, body: "Badge not found"} = response
        assert_in_delta duration, 5_000, 1_500
      end
    end)

    refute_received {:list_keyset, _, _}
    # Attempts to connect end with the request. A few processes are the server's own.
    assert_in_delta length(Process.list()), processes, 5
  end

  test "service that drops the connection does not make the client wait for long" do
    drop_connections(:plumber_grpc_endpoint)

    capture_log(fn ->
      for index <- 1..10 do
        {duration, response} = timed_get("/badges/testproject/branches/#{index}.svg")

        # It depends on the moment whether the connection or the call fails.
        assert response in [badge("unknown"), not_found()]
        assert duration < 6_500
      end
    end)
  end

  test "connections are closed after the call" do
    Http.get("/badges/warmup.svg")
    before = wait_for_connections(0)

    for index <- 1..50 do
      assert Http.get("/badges/project#{index}.svg") == badge("passed")
    end

    assert wait_for_connections(before) == before
  end

  defp unreachable(service), do: Application.put_env(:badges, service, "127.0.0.1:1")

  defp drop_connections(service) do
    {:ok, listener} = :gen_tcp.listen(0, ip: {127, 0, 0, 1}, linger: {true, 0}, active: false)
    {:ok, port} = :inet.port(listener)
    Application.put_env(:badges, service, "127.0.0.1:#{port}")

    start_supervised!({Task, fn -> drop_next(listener) end})
  end

  defp drop_next(listener) do
    {:ok, socket} = :gen_tcp.accept(listener)
    :gen_tcp.close(socket)
    drop_next(listener)
  end

  defp timed_get(path) do
    {duration, response} = :timer.tc(fn -> Http.get(path, timeout: 20_000) end)
    {duration / 1_000, response}
  end

  # A connection may need a moment to go away after the badge was sent.
  defp wait_for_connections(expected, attempts \\ 50) do
    count = Enum.count(Port.list(), &(:inet.peername(&1) == {:ok, {{127, 0, 0, 1}, 50_052}}))

    if count <= expected or attempts == 0 do
      count
    else
      Process.sleep(20)
      wait_for_connections(expected, attempts - 1)
    end
  end

  defp decode(module, fixture) do
    bytes = "test/fixtures/#{fixture}.hex" |> File.read!() |> String.replace(~r/\s/, "")
    bytes |> Base.decode16!(case: :lower) |> module.decode()
  end

  defp hex(bytes), do: Base.encode16(bytes, case: :lower)

  defp not_found do
    %{
      status: 404,
      headers: [
        {"cache-control", "max-age=0, private, must-revalidate"},
        {"connection", "close"},
        {"content-length", "15"},
        {"content-type", "text/plain; charset=utf-8"},
        {"server", "Cowboy"}
      ],
      body: "Badge not found"
    }
  end

  defp badge(variant) do
    svg = File.read!("assets/badges/semaphore/#{variant}.svg")

    %{
      status: 200,
      headers: [
        {"cache-control", "max-age=0, private, must-revalidate"},
        {"connection", "close"},
        {"content-length", svg |> byte_size() |> Integer.to_string()},
        {"content-type", "image/svg+xml; charset=utf-8"},
        {"server", "Cowboy"}
      ],
      body: svg
    }
  end
end
