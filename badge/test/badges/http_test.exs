defmodule Badges.HttpTest do
  @moduledoc """
  What a client gets over a real connection. Badges are embedded in other pages and
  cached by them, so the headers and the bytes of the image are part of the contract.
  """

  use ExUnit.Case

  import ExUnit.CaptureLog

  alias InternalApi.Plumber.ListKeysetResponse
  alias InternalApi.Projecthub.DescribeResponse
  alias Support.{Backend, Factories, Http}

  @not_found "Badge not found"
  @project_not_found "Project not found - for private projects check: " <>
                       "https://docs.semaphoreci.com/article/166-status-badges#private-projects-on-semaphore"

  @initializing 0
  @done 5
  @results %{0 => "passed", 1 => "stopped", 2 => "canceled", 3 => "failed"}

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

  describe "answer" do
    for style <- ["semaphore", "shields"], {result, variant} <- @results do
      test "#{style} badge of a #{variant} pipeline" do
        Backend.stub_pipeline(state: @done, result: unquote(result))

        assert Http.get("/badges/testproject.svg?style=#{unquote(style)}") ==
                 badge(unquote(variant), unquote(style))
      end
    end

    for style <- ["semaphore", "shields"] do
      test "#{style} badge of a pipeline that is not done" do
        Backend.stub_pipeline(state: @initializing, result: 0)

        assert Http.get("/badges/testproject.svg?style=#{unquote(style)}") ==
                 badge("pending", unquote(style))
      end

      test "#{style} badge of a branch without pipelines" do
        Backend.respond_pipeline(%ListKeysetResponse{pipelines: []})

        assert Http.get("/badges/testproject.svg?style=#{unquote(style)}") ==
                 badge("unknown", unquote(style))
      end
    end

    test "health check" do
      headers = [
        {"cache-control", "max-age=0, private, must-revalidate"},
        {"connection", "close"},
        {"content-length", "2"},
        {"server", "Cowboy"}
      ]

      assert Http.get("/is_alive", headers: []) == %{status: 200, headers: headers, body: "OK"}
    end

    test "page that does not exist" do
      assert Http.get("/") == text(404, @not_found)
      assert Http.get("/badges/testproject") == text(404, @not_found)
    end
  end

  describe "state and result of the pipeline" do
    # 6 and 7, and 4 and 5, are numbers that the generated code does not know.
    for state <- 0..7, result <- 0..5 do
      variant = if state == @done, do: Map.get(@results, result, "pending"), else: "pending"

      test "state #{state} and result #{result} is #{variant}" do
        Backend.stub_pipeline(state: unquote(state), result: unquote(result))

        assert Http.get("/badges/testproject.svg") == badge(unquote(variant))
      end
    end

    test "unset state and result is pending" do
      Backend.respond_pipeline(%ListKeysetResponse{
        pipelines: [%InternalApi.Plumber.Pipeline{ppl_id: "1"}]
      })

      assert Http.get("/badges/testproject.svg") == badge("pending")
    end
  end

  describe "branch in the URL" do
    @branches [
      {"master", "master"},
      {"feature/a/b", "feature/a/b"},
      {"feature%2Fa", "feature/a"},
      {"a+b", "a+b"},
      {"a%2Bb", "a+b"},
      {"a%20b", "a b"},
      {"%C5%A1ljiva", "šljiva"},
      {"šljiva", "šljiva"},
      {"a%23b", "a#b"},
      {"a%3Fb", "a?b"},
      {"a%0Ab", "a\nb"},
      {"a%00b", <<"a", 0, "b">>},
      {"a.svg.b", "a.svg.b"},
      {"a.svg/b", "a.svg/b"},
      {"a//b", "a/b"},
      {"../b", "../b"},
      {"%2e%2e/b", "../b"},
      {"a;b&c|d", "a;b&c|d"},
      {"{a}", "{a}"},
      {String.duplicate("a", 7000), String.duplicate("a", 7000)}
    ]

    for {{url, branch}, index} <- Enum.with_index(@branches) do
      test "#{index}: #{String.slice(url, 0, 20)}" do
        assert Http.get("/badges/testproject/branches/#{unquote(url)}.svg") == badge("passed")
        assert_received {:list_keyset, %{label: unquote(branch)}, _}
      end
    end

    test "is master when the URL has none" do
      assert Http.get("/badges/testproject.svg") == badge("passed")
      assert_received {:list_keyset, %{label: "master"}, _}
    end

    test "is not looked up without the extension" do
      for path <- ["master", "a.svg/b", "a.SVG", ""] do
        assert Http.get("/badges/testproject/branches/#{path}") == text(404, @not_found)
      end

      refute_received {:describe, _, _}
    end

    test "with a malformed percent code gets an empty 500" do
      capture_log(fn ->
        for branch <- ["a%", "a%zzb", "a%2", "%%41", "a/b%/c"] do
          assert Http.get("/badges/testproject/branches/#{branch}.svg") == empty(500)
        end
      end)

      refute_received {:describe, _, _}
    end

    test "that is not valid UTF-8 gets the badge of a branch without pipelines" do
      Backend.fail(PipelineMock, GRPC.Status.internal())

      for branch <- ["%E9", "a%FFb", <<0xE9>>] do
        assert Http.get("/badges/testproject/branches/#{branch}.svg") ==
                 badge("unknown", "semaphore")
      end
    end

    test "longer than a request line may be gets an empty 414" do
      capture_log(fn ->
        response = Http.get("/badges/testproject/branches/#{String.duplicate("a", 9000)}.svg")

        assert response.status == 414
        assert response.body == ""
      end)
    end
  end

  describe "project in the URL" do
    test "is decoded, and empty segments are dropped" do
      for {path, name} <- [
            {"/badges/a%20b.svg", "a b"},
            {"/badges/a%2Fb.svg", "a/b"},
            {"//badges//c.svg", "c"},
            {"/badges/d.svg/", "d"},
            {"/badges/100%25zz.svg", "100%zz"}
          ] do
        assert Http.get(path) == badge("passed")
        assert_received {:describe, %{name: ^name}, _}
      end
    end

    test "that is not valid UTF-8 gets a 404" do
      Backend.fail(ProjectMock, GRPC.Status.internal())

      for name <- ["%E9", "a%FFb", <<0xE9>>] do
        assert Http.get("/badges/#{name}.svg") == text(404, @not_found)
      end
    end

    test "or in any other path with a malformed percent code gets an empty 500" do
      capture_log(fn ->
        for path <- ["/badges/a%zz.svg", "/a%zz", "/is_alive/%"] do
          assert Http.get(path) == empty(500)
        end
      end)
    end
  end

  describe "request method" do
    test "other than GET gets a 404" do
      for method <- ["POST", "PUT", "PATCH", "DELETE", "OPTIONS", "get"] do
        assert Http.request(method, "/badges/testproject.svg") == text(404, @not_found)
      end
    end

    test "HEAD gets a 404 without a body" do
      expected = %{text(404, @not_found) | body: ""}

      assert Http.request("HEAD", "/badges/testproject.svg") == expected
      assert Http.request("HEAD", "/is_alive") == expected
    end
  end

  describe "private project" do
    @key "a1b2c3d4-2222-3333-4444-5555555555ef"

    setup do
      Backend.stub_project([id: @key], public: false)

      :ok
    end

    test "is visible with its key" do
      for {query, index} <-
            Enum.with_index([
              "key=#{@key}",
              "key=other&key=#{@key}",
              "key=%61#{String.trim_leading(@key, "a")}"
            ]) do
        assert Http.get("/badges/visible#{index}.svg?#{query}") == badge("passed")
      end
    end

    test "is not visible without its exact key" do
      for {query, index} <-
            Enum.with_index([
              "",
              "key",
              "key=",
              "key=other",
              "key=#{String.upcase(@key)}",
              "key=#{@key}+",
              "key=#{@key}%00",
              "key=#{@key}&key=other",
              "key=#{@key}&key",
              "key[]=#{@key}",
              "key[]=other&key[]=#{@key}",
              "KEY=#{@key}"
            ]) do
        assert Http.get("/badges/hidden#{index}.svg?#{query}") == text(404, @project_not_found)
      end

      refute_received {:list_keyset, _, _}
    end

    test "stays hidden after somebody with the key has seen it" do
      assert Http.get("/badges/testproject.svg?key=#{@key}") == badge("passed")
      assert Http.get("/badges/testproject.svg") == text(404, @project_not_found)
      assert Http.get("/badges/testproject.svg?key=other") == text(404, @project_not_found)
    end
  end

  describe "style" do
    test "that does not exist gets a 404" do
      for style <- [
            "foo",
            "",
            "%C5%A1",
            "%E9",
            "shields%00",
            "../badges/semaphore",
            "../../../etc"
          ] do
        assert Http.get("/badges/testproject.svg?style=#{style}") == text(404, @not_found)
      end

      for query <- ["style[]=shields", "style[a]=shields"] do
        assert Http.get("/badges/testproject.svg?#{query}") == text(404, @not_found)
      end
    end

    test "is the last one given, and semaphore by default" do
      assert Http.get("/badges/testproject.svg?style=foo&style=shields") ==
               badge("passed", "shields")

      assert Http.get("/badges/testproject.svg?style=%73hields") == badge("passed", "shields")
      assert Http.get("/badges/testproject.svg?style&style=shields") == badge("passed", "shields")

      for query <- ["style", "style=foo&style", "style&styles=1", "a&style&b", "other=1", "&"] do
        assert Http.get("/badges/testproject.svg?#{query}") == badge("passed", "semaphore")
      end
    end
  end

  describe "query" do
    test "with a malformed percent code gets an empty 500 for a badge" do
      capture_log(fn ->
        for query <- ["style=%zz", "key=%", "other=%2", "%zz", "a=%25&b=%2z"] do
          assert Http.get("/badges/testproject.svg?#{query}") == empty(500)
          assert Http.get("/badges/testproject/branches/a.svg?#{query}") == empty(500)
        end
      end)
    end

    test "with a malformed percent code does not matter where it is not read" do
      assert %{status: 200} = Http.get("/is_alive?a=%zz")
      assert Http.get("/badges/testproject?a=%zz") == text(404, @not_found)
      assert Http.get("/?a=%zz") == text(404, @not_found)
    end

    test "may be long and have many parameters" do
      many = Enum.map_join(1..1_000, "&", &"a#{&1}")

      assert Http.get("/badges/testproject.svg?#{many}&style=shields") ==
               badge("passed", "shields")
    end
  end

  describe "organization header" do
    test "is sent on to the project service" do
      Http.get("/badges/testproject.svg", headers: ["X-Semaphore-Org-Id: org"])

      assert_received {:describe, %{metadata: %{org_id: "org"}}, _}
    end

    test "is required: a badge without it gets an empty 500" do
      capture_log(fn ->
        assert Http.get("/badges/testproject.svg", headers: []) == empty(500)
      end)

      refute_received {:describe, _, _}
    end
  end

  describe "headers" do
    test "that are too large or too many get an empty 431 and a line in the log" do
      for headers <- [["a: " <> String.duplicate("a", 5_000)], Enum.map(1..101, &"a#{&1}: b")] do
        log =
          capture_log(fn ->
            assert %{status: 431, body: ""} = Http.get("/is_alive", headers: headers)
          end)

        assert log =~ "[error] Cowboy returned 431"
      end
    end
  end

  describe "project service" do
    test "without an answer that has a project gets a 404" do
      for {response, index} <-
            Enum.with_index([
              %DescribeResponse{metadata: Factories.response_meta(:NOT_FOUND)},
              %DescribeResponse{metadata: Factories.response_meta(:FAILED_PRECONDITION)}
            ]) do
        Backend.respond_project(response)

        assert Http.get("/badges/project#{index}.svg") == text(404, @project_not_found)
      end

      Backend.respond_project(%DescribeResponse{})
      assert Http.get("/badges/project.svg") == text(404, @not_found)
    end
  end

  test "request writes these log lines and no others" do
    log = capture_log(fn -> Http.get("/badges/testproject.svg") end)
    assert Regex.scan(~r/\[\w+\]/, log) == [["[info]"], ["[info]"]]
    assert log =~ "Metadata: nil"

    log = capture_log(fn -> Http.get("/badges/testproject.svg") end)
    assert Regex.scan(~r/\[\w+\]/, log) == [["[info]"]]
  end

  test "every request is logged with method, path, status and duration" do
    log = capture_log(fn -> Http.get("/badges/testproject/branches/a%20b.svg?key=1") end)
    assert log =~ ~r"\[info\]\s+GET /badges/testproject/branches/a%20b.svg 200 \d+\.\dms"

    log = capture_log(fn -> Http.request("POST", "/is_alive") end)
    assert log =~ ~r"\[info\]\s+POST /is_alive 404 \d+\.\dms"
  end

  defp badge(variant, style \\ "semaphore") do
    svg = File.read!("assets/badges/#{style}/#{variant}.svg")
    response(200, "image/svg+xml; charset=utf-8", svg)
  end

  defp text(status, body), do: response(status, "text/plain; charset=utf-8", body)

  defp empty(status) do
    %{status: status, headers: [{"connection", "close"}, {"content-length", "0"}], body: ""}
  end

  defp response(status, type, body) do
    headers = [
      {"cache-control", "max-age=0, private, must-revalidate"},
      {"connection", "close"},
      {"content-length", body |> byte_size() |> Integer.to_string()},
      {"content-type", type},
      {"server", "Cowboy"}
    ]

    %{status: status, headers: headers, body: body}
  end
end
