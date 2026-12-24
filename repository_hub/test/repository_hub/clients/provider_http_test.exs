defmodule RepositoryHub.ProviderHttpTest do
  @moduledoc """
  The provider clients on top of the real HTTP libraries, against a local server.

  The libraries hand over header names as the server wrote them, and the clients depend on it:
  `Link` and `Location` are looked up by tentacat, `ETag` and `X-OAuth-Scopes` by our code.
  """

  use RepositoryHub.Case, async: false

  import Mock
  import ExUnit.CaptureLog

  alias InternalApi.Repository.RepositoryService

  alias RepositoryHub.{
    BitbucketClient,
    FakeHttpServer,
    GithubApi,
    GithubChecksClient,
    GithubClient,
    GitlabClient,
    RepositoryModelFactory
  }

  @repository %{repo_owner: "dummy", repo_name: "repository"}
  @token "a-token"

  @not_found GRPC.Status.not_found()
  @precondition GRPC.Status.failed_precondition()
  @unavailable GRPC.Status.unavailable()
  @permission_denied GRPC.Status.permission_denied()

  # The clients have the providers' addresses built in, so calls are sent to the local server
  # right in front of the HTTP library.
  defp with_provider(handler, fun) do
    server = FakeHttpServer.start(handler)
    with_server(server, fn -> fun.(server) end)
  end

  defp with_server(server, fun) do
    local = &String.replace(&1, ~r{^https://[^/]+}, server)

    Tesla.Mock.mock(fn env ->
      with {:ok, env} <- Tesla.Adapter.Hackney.call(%{env | url: local.(env.url)}, env.opts[:adapter]), do: env
    end)

    with_mocks([
      {Tentacat.Client, [:passthrough],
       [new: fn auth -> %Tentacat.Client{auth: auth, endpoint: local.("https://api.github.com/")} end]},
      {HTTPoison, [:passthrough],
       [
         get: fn url, headers, options -> passthrough([local.(url), headers, options]) end,
         post: fn url, body, headers, options -> passthrough([local.(url), body, headers, options]) end,
         delete: fn url, headers, options -> passthrough([local.(url), headers, options]) end
       ]}
    ]) do
      fun.()
    end
  end

  # GitHub's answer to the check of the remaining calls, which comes before every other call.
  defp github(handler) do
    fn
      %{path: "/rate_limit"} -> {200, [], %{rate: %{remaining: 5_000}}}
      request -> handler.(request)
    end
  end

  defp answer(status, headers, body \\ %{}), do: github(fn _request -> {status, headers, body} end)

  # The page a request asks for, with a link to the next one while there is one.
  defp page(request, items) do
    number = if request.query["page"] in [nil, ""], do: 1, else: String.to_integer(request.query["page"])
    next = "<http://#{request.headers["host"]}#{request.path}?page=#{number + 1}>; rel=\"next\""
    last = "<http://#{request.headers["host"]}#{request.path}?page=#{length(items)}>; rel=\"last\""
    headers = if number < length(items), do: [{"Link", "#{next}, #{last}"}], else: []

    {200, headers, Enum.at(items, number - 1)}
  end

  describe "GitHub, lists" do
    test "follows every page of the repositories" do
      pages = [[%{id: 1}, %{id: 2}], [%{id: 3}], [%{id: 4}]]

      with_provider(github(&page(&1, pages)), fn _server ->
        assert {:ok, repositories} = GithubClient.list_repositories(%{type: "all"}, token: @token)
        assert Enum.map(repositories, & &1["id"]) == [1, 2, 3, 4]
      end)
    end

    test "follows every page of the collaborators and returns the etag of the first" do
      pages = [[%{login: "a"}], [%{login: "b"}], [%{login: "c"}]]

      handler = fn request ->
        {status, headers, body} = page(request, pages)
        {status, [{"ETag", "W/\"page-#{Map.get(request.query, "page", "1")}\""} | headers], body}
      end

      with_provider(github(handler), fn _server ->
        assert {:ok, {collaborators, headers}} =
                 GithubClient.list_repository_collaborators(@repository, token: @token)

        assert Enum.map(collaborators, & &1["login"]) == ["a", "b", "c"]
        assert headers == [etag: "W/\"page-1\""]
      end)
    end

    test "sends the caller's etag and reports that nothing changed" do
      handler = fn %{headers: %{"if-none-match" => "W/\"known\""}} -> {304, [{"ETag", "W/\"known\""}], ""} end

      with_provider(github(handler), fn _server ->
        assert GithubClient.list_repository_collaborators(@repository, token: @token, etag: "W/\"known\"") ==
                 {:ok, {[], [no_content: true]}}
      end)
    end

    test "the etag travels from GitHub to our caller and back" do
      handler = fn
        %{headers: %{"if-none-match" => "\"v1\""}} -> {304, [{"ETag", "\"v1\""}], ""}
        _request -> {200, [{"ETag", "\"v1\""}], [%{id: 1, login: "a", permissions: %{push: true}}]}
      end

      repository = RepositoryModelFactory.github_repo()
      request = %InternalApi.Repository.ListCollaboratorsRequest{repository_id: repository.id}
      {:ok, channel} = GRPC.Stub.connect("localhost:50051")

      list = fn metadata ->
        {:ok, response, %{headers: headers}} =
          RepositoryService.Stub.list_collaborators(channel, request, metadata: metadata, return_headers: true)

        {Enum.map(response.collaborators, &{&1.id, &1.login, &1.permission}), headers}
      end

      with_provider(github(handler), fn _server ->
        assert {[{"1", "a", :WRITE}], %{"etag" => "\"v1\""}} = list.(%{})
        assert {[], %{"x-semaphore-status" => "no-content"}} = list.(%{"if-none-match" => "\"v1\""})
      end)

      GRPC.Stub.disconnect(channel)
    end

    test "follows every page of the check runs" do
      runs = Enum.map(1..130, &%{id: &1, name: "ci", external_id: "semaphore:1"})

      handler = fn %{query: %{"page" => page}} ->
        chunk = runs |> Enum.chunk_every(100) |> Enum.at(String.to_integer(page) - 1, [])
        {200, [{"Content-Type", "application/json; charset=utf-8"}], %{check_runs: chunk}}
      end

      params = Map.merge(@repository, %{commit_sha: "abc", name: "ci", app_id: "1", external_id: "semaphore:1"})

      with_provider(json(handler), fn _server ->
        assert {:ok, found} = GithubChecksClient.list_check_runs(params, token: @token)
        assert length(found) == 130
      end)
    end
  end

  describe "GitHub, redirects" do
    test "follows a renamed repository" do
      handler = fn
        %{path: "/repos/dummy/repository"} = request ->
          {301, [{"Location", "http://#{request.headers["host"]}/repositories/7"}], %{message: "Moved Permanently"}}

        %{path: "/repositories/7", headers: %{"authorization" => "token " <> @token}} ->
          {200, [],
           %{
             id: 7,
             name: "renamed",
             full_name: "dummy/renamed",
             private: true,
             created_at: "2020-01-02T03:04:05Z",
             owner: %{login: "dummy"},
             permissions: %{admin: true},
             default_branch: "main",
             ssh_url: "git@github.com:dummy/renamed.git"
           }}
      end

      with_provider(github(handler), fn _server ->
        assert {:ok, repository} = GithubClient.find_repository(@repository, token: @token)
        assert repository.name == "renamed"
        assert repository.id == "7"
        assert DateTime.to_iso8601(repository.created_at) == "2020-01-02T03:04:05Z"
      end)
    end
  end

  describe "GitHub, a missing repository or key" do
    @contact "please visit https://docs.semaphoreci.com/using-semaphore/connect-github#troubleshooting-guide to read more."

    for {scopes, status, message} <- [
          {"admin:repo_hook, repo, user:email", @not_found, "Repository not found."},
          {"public_repo, user:email", @not_found,
           "Repository not found. If this is a private repository, it looks like you haven't authorized Semaphore with GitHub, #{@contact}"},
          {nil, @precondition, "Error while looking up repository dummy/repository"}
        ] do
      test "repository, token with scopes #{inspect(scopes)}" do
        with_provider(answer(404, scopes(unquote(scopes))), fn _server ->
          assert GithubClient.find_repository(@repository, token: @token) ==
                   {:error, %{status: unquote(status), message: unquote(message)}}
        end)
      end
    end

    for {scopes, message} <- [
          {"repo, user:email", "Error while setting deploy key on GitHub. Please contact support."},
          {"user:email", "It looks like you haven't authorized Semaphore with GitHub, #{@contact}"},
          {nil, "Error while setting deploy key on GitHub. Please contact support."}
        ] do
      test "new deploy key, token with scopes #{inspect(scopes)}" do
        params = Map.merge(@repository, %{title: "key", key: "ssh-rsa AAAA", read_only: true})

        with_provider(answer(404, scopes(unquote(scopes))), fn _server ->
          assert GithubClient.create_deploy_key(params, token: @token) ==
                   {:error, %{status: @precondition, message: unquote(message)}}
        end)
      end
    end

    for {scopes, status, message} <- [
          {"repo, user:email", @precondition,
           "Webhook is not present, or OAuth API token owner has no access to the repository."},
          {"public_repo", @precondition,
           "Webhook is not present, OAuth API token owner has no access to the repository, or this is a private repository."},
          {"user:email", @precondition, "OAuth API token owner has broken connection between Semaphore and GitHub."},
          {nil, @not_found, "Semaphore couldn't fetch the webhook from GitHub."}
        ] do
      test "webhook, token with scopes #{inspect(scopes)}" do
        params = Map.merge(@repository, %{url: "https://hooks.example.com", events: ["push"]})

        with_provider(answer(404, scopes(unquote(scopes))), fn _server ->
          assert GithubClient.find_webhook(params, token: @token) ==
                   {:error, %{status: unquote(status), message: unquote(message)}}
        end)
      end
    end

    defp scopes(nil), do: []
    defp scopes(scopes), do: [{"X-OAuth-Scopes", scopes}]
  end

  # The status code of the answer decides whether the caller sends a commit status again.
  describe "GitHub, commit status" do
    @commit_status %{commit_sha: "abc", status: "success", url: "https://example.com", description: "ok"}

    defp create_commit_status do
      params = @repository |> Map.merge(@commit_status) |> Map.put(:context, "ci/#{System.unique_integer()}")
      GithubClient.create_build_status(params, token: @token)
    end

    test "is created" do
      handler = fn %{method: "POST", path: "/repos/dummy/repository/statuses/abc"} = request ->
        {201, [], Map.put(Jason.decode!(request.body), "id", 1)}
      end

      with_provider(github(handler), fn _server ->
        assert {:ok, %{"id" => 1, "state" => "success", "target_url" => "https://example.com"}} =
                 create_commit_status()
      end)
    end

    for {status, body, grpc_status, message} <- [
          {401, %{message: "Bad credentials"}, @precondition, "Can't create a commit status on GitHub."},
          {403, %{message: "Forbidden"}, @precondition, "Can't create a commit status on GitHub. Forbidden"},
          {404, %{message: "Not Found"}, @precondition, "Can't create a commit status on GitHub. Not Found"},
          {422, %{message: "No commit found", errors: [%{message: "é & 100%"}]}, @precondition,
           "Can't create a commit status on GitHub. é & 100% No commit found"},
          {429, %{message: "Too many requests"}, @precondition, "Can't create a commit status on GitHub."},
          {500, %{message: "Server Error"}, @unavailable, "GitHub is unavailable."},
          {503, "", @unavailable, "GitHub is unavailable."}
        ] do
      test "#{status} from GitHub" do
        with_provider(answer(unquote(status), [], unquote(Macro.escape(body))), fn _server ->
          assert create_commit_status() == {:error, %{status: unquote(grpc_status), message: unquote(message)}}
        end)
      end
    end

    test "a token that GitHub refuses" do
      with_provider(fn _request -> {401, [], %{message: "Bad credentials"}} end, fn _server ->
        assert {:error, %{status: @precondition, message: "It looks like you haven't authorized" <> _}} =
                 create_commit_status()
      end)
    end

    test "too few calls left" do
      with_provider(fn _request -> {200, [], %{rate: %{remaining: 1_000}}} end, fn _server ->
        assert create_commit_status() == {:error, :rate_limit}
      end)
    end

    test "a connection that is cut raises" do
      with_provider(github(fn _request -> :close end), fn _server ->
        assert_raise HTTPoison.Error, ":closed", fn -> create_commit_status() end
      end)
    end

    test "a refused connection raises" do
      with_server("http://localhost:1", fn ->
        assert_raise HTTPoison.Error, ":econnrefused", fn -> create_commit_status() end
      end)
    end
  end

  describe "GitHub, check run" do
    @check_run %{name: "ci", head_sha: "abc", status: "completed", conclusion: "success"}

    defp create_check_run do
      GithubChecksClient.create_check_run(Map.merge(@repository, @check_run), token: @token)
    end

    test "is created" do
      handler = fn %{method: "POST", path: "/repos/dummy/repository/check-runs"} = request ->
        assert request.headers["authorization"] == "Bearer #{@token}"
        assert request.headers["content-type"] == "application/json"
        {201, [{"Content-Type", "application/json; charset=utf-8"}], Jason.decode!(request.body)}
      end

      with_provider(json(handler), fn _server ->
        assert create_check_run() ==
                 {:ok, %{"name" => "ci", "head_sha" => "abc", "status" => "completed", "conclusion" => "success"}}
      end)
    end

    for {name, status, headers, message, expected} <- [
          {"missing permission", 403, [], "Resource not accessible by integration",
           {:error,
            %{
              status: @permission_denied,
              message: "GitHub App installation is missing the permission for create_check_run"
            }}},
          {"another refusal", 403, [], "Must have admin rights",
           {:error,
            %{
              status: @precondition,
              message: "GitHub API create_check_run failed (status 403): Must have admin rights"
            }}},
          {"no calls left", 403, [{"X-RateLimit-Remaining", "0"}], "Forbidden", {:error, :rate_limit}},
          {"wait before the next call", 403, [{"Retry-After", "60"}], "Forbidden", {:error, :rate_limit}},
          {"too many calls", 429, [], "Too many requests", {:error, :rate_limit}},
          {"not found", 404, [], "Not Found",
           {:error, %{status: @precondition, message: "GitHub API create_check_run failed (status 404): Not Found"}}},
          {"server error", 502, [], "Bad Gateway",
           {:error, %{status: @unavailable, message: "GitHub API create_check_run failed (status 502): Bad Gateway"}}}
        ] do
      test "#{status}, #{name}" do
        handler = fn _request ->
          {unquote(status), [{"Content-Type", "application/json"} | unquote(headers)], %{message: unquote(message)}}
        end

        with_provider(json(handler), fn _server ->
          assert create_check_run() == unquote(Macro.escape(expected))
        end)
      end
    end

    test "a connection that is cut" do
      with_provider(json(fn _request -> :close end), fn _server ->
        assert create_check_run() ==
                 {:error, %{status: @unavailable, message: "GitHub API create_check_run transport error"}}
      end)
    end

    test "a refused connection counts as too few calls left" do
      with_server("http://localhost:1", fn ->
        log = capture_log(fn -> assert create_check_run() == {:error, :rate_limit} end)
        assert log =~ "Failed to get the rate limit reason=:econnrefused"
      end)
    end

    test "gives up on a connect that takes too long" do
      call = fn client -> Tesla.get(client, "/slow") end

      with_server("http://192.0.2.1", fn ->
        # the check of the remaining calls times out and counts as too few calls left
        {time, result} = :timer.tc(fn -> GithubApi.with_client(@token, "dummy", :create_check_run, call) end)
        assert result == {:error, :rate_limit}
        assert time < 6_500_000
      end)
    end

    # Tesla reads a body as JSON only with this content type.
    defp json(handler) do
      fn
        %{path: "/rate_limit"} -> {200, [{"Content-Type", "application/json"}], %{rate: %{remaining: 5_000}}}
        request -> handler.(request)
      end
    end
  end

  describe "GitLab" do
    test "gives the caller the address of the next page, and reads it from there" do
      pages = [[%{id: 1}], [%{id: 2}], [%{id: 3}]]

      with_provider(&page(&1, pages), fn _server ->
        ids =
          ""
          |> Stream.unfold(fn
            nil ->
              nil

            token ->
              {:ok, page} = GitlabClient.list_repositories(%{page_token: token, only_public?: false}, token: @token)
              {Enum.map(page.items, & &1["id"]), if(page.next_page_token != "", do: page.next_page_token)}
          end)
          |> Enum.to_list()

        assert ids == [[1], [2], [3]]
      end)
    end

    for {status, body, expected} <- [
          {401, %{message: "401 Unauthorized"}, {:error, "401 Unauthorized"}},
          {403, %{error: "insufficient_scope"}, {:error, "insufficient_scope"}},
          {404, %{message: "404 Project Not Found"}, {:error, "404 Project Not Found"}},
          {429, %{message: "Retry later"}, {:error, "Retry later"}},
          {500, %{message: "500"}, {:error, %{status: @unavailable, message: "GitLab is unavailable. Status: 500"}}}
        ] do
      test "commit status, #{status} from GitLab" do
        with_provider(fn _request -> {unquote(status), [], unquote(Macro.escape(body))} end, fn _server ->
          assert GitlabClient.create_build_status(provider_status(), token: @token) == unquote(Macro.escape(expected))
        end)
      end
    end

    test "commit status, connection cut or refused" do
      with_provider(fn _request -> :close end, fn _server ->
        assert {:error, %HTTPoison.Error{reason: :closed}} =
                 GitlabClient.create_build_status(provider_status(), token: @token)
      end)

      with_server("http://localhost:1", fn ->
        assert {:error, %HTTPoison.Error{reason: :econnrefused}} =
                 GitlabClient.create_build_status(provider_status(), token: @token)
      end)
    end
  end

  describe "Bitbucket" do
    for {status, body, expected} <- [
          {400, "Bad request", {:error, "Bad request"}},
          {401, "", {:error, ""}},
          {404, "Not found", {:error, "Not found"}},
          {429, "Rate limit for this resource has been exceeded",
           {:error, "Rate limit for this resource has been exceeded"}},
          {503, "", {:error, %{status: @unavailable, message: "Bitbucket is unavailable. Status: 503"}}}
        ] do
      test "commit status, #{status} from Bitbucket" do
        with_provider(fn _request -> {unquote(status), [], unquote(body)} end, fn _server ->
          assert BitbucketClient.create_build_status(provider_status(), token: @token) ==
                   unquote(Macro.escape(expected))
        end)
      end
    end

    test "commit status, connection cut or refused" do
      with_provider(fn _request -> :close end, fn _server ->
        assert {:error, %HTTPoison.Error{reason: :closed}} =
                 BitbucketClient.create_build_status(provider_status(), token: @token)
      end)

      with_server("http://localhost:1", fn ->
        assert {:error, %HTTPoison.Error{reason: :econnrefused}} =
                 BitbucketClient.create_build_status(provider_status(), token: @token)
      end)
    end
  end

  defp provider_status do
    Map.merge(@repository, %{
      commit_sha: "abc",
      state: "success",
      status: "SUCCESSFUL",
      url: "https://example.com",
      description: "ok",
      context: "ci"
    })
  end
end
