defmodule Badges.CacheExpiryTest do
  @moduledoc """
  How long an answer is reused: 5 seconds for a badge, 10 for a pipeline and 60 for a project.
  """

  use ExUnit.Case

  alias Badges.{Badge, CacheKey}
  alias Support.{Backend, Factories, Http}

  @org_id Http.org_id()

  setup_all do
    start_supervised!(Http.server())

    :ok
  end

  setup do
    Cachex.reset(:badges_cache)
    Backend.stub_project()
    Backend.stub_pipeline()

    :ok
  end

  test "badge, pipeline and project expire after 5, 10 and 60 seconds" do
    Http.get("/badges/testproject.svg")

    assert_expires_in(["badge", @org_id, "testproject", "master", nil], 5_000)
    assert_expires_in(["pipeline", project_id(), "master", ".semaphore/semaphore.yml"], 10_000)
    assert_expires_in(["project", @org_id, "testproject", nil], 60_000)
    assert Cachex.size!(:badges_cache) == 3
  end

  test "expired entry is fetched again" do
    fetch = fn value -> Badges.Cache.fetch!(["expiry"], 50, fn -> {:commit, value} end) end

    assert fetch.(1) == 1
    assert fetch.(2) == 1
    Process.sleep(100)
    assert fetch.(3) == 3
  end

  test "reading an entry does not make it live longer" do
    Http.get("/badges/testproject.svg")
    before = ttl(["badge", @org_id, "testproject", "master", nil])
    Process.sleep(50)
    Http.get("/badges/testproject.svg")

    assert ttl(["badge", @org_id, "testproject", "master", nil]) <= before - 50
  end

  test "second request for a badge does not call the services" do
    for _ <- 1..3, do: Http.get("/badges/testproject.svg")

    assert_received {:describe, _, _}
    assert_received {:list_keyset, _, _}
    refute_received {:describe, _, _}
    refute_received {:list_keyset, _, _}
  end

  test "other branch, style and project ask only for what is missing" do
    Http.get("/badges/testproject.svg")
    assert_received {:describe, _, _}
    assert_received {:list_keyset, _, _}

    Http.get("/badges/testproject/branches/other.svg")
    refute_received {:describe, _, _}
    assert_received {:list_keyset, _, _}

    Http.get("/badges/testproject.svg?style=shields")
    refute_received {:list_keyset, _, _}

    Http.get("/badges/other.svg")
    assert_received {:describe, _, _}
    refute_received {:list_keyset, _, _}
  end

  test "requests at the same time make one call and get the same answer" do
    test = self()
    project = Factories.project([], public: true)

    GrpcMock.stub(ProjectMock, :describe, fn _, _ ->
      send(test, :describe)
      Process.sleep(200)

      %InternalApi.Projecthub.DescribeResponse{
        metadata: Factories.response_meta(:OK),
        project: project
      }
    end)

    badges =
      1..20
      |> Enum.map(fn _ -> Task.async(fn -> Http.get("/badges/testproject.svg") end) end)
      |> Enum.map(&Task.await/1)

    assert [%{status: 200}] = Enum.uniq(badges)
    assert_received :describe
    refute_received :describe
  end

  test "answer without a project is not kept" do
    Backend.respond_project(%InternalApi.Projecthub.DescribeResponse{
      metadata: Factories.response_meta(:NOT_FOUND)
    })

    assert Badge.variant(@org_id, "testproject", "master", nil) == {:error, :project_not_found}
    assert Cachex.size!(:badges_cache) == 0
  end

  test "branch without pipelines is kept for the badge only" do
    Backend.respond_pipeline(%InternalApi.Plumber.ListKeysetResponse{pipelines: []})
    Http.get("/badges/testproject.svg")

    assert Cachex.size!(:badges_cache) == 2
    assert_expires_in(["badge", @org_id, "testproject", "master", nil], 5_000)
  end

  defp project_id, do: Factories.project().metadata.id

  defp assert_expires_in(key_parts, expected) do
    left = ttl(key_parts)
    assert left > expected - 3_000 and left <= expected
  end

  defp ttl(key_parts) do
    {:ok, left} = Cachex.ttl(:badges_cache, CacheKey.calculate(key_parts))
    left
  end
end
