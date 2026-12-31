defmodule RepositoryHub.GithubClientCollaboratorsTest do
  @moduledoc """
  Mocks only the HTTP layer, to check what is sent to GitHub.
  """
  use RepositoryHub.Case, async: false

  alias RepositoryHub.GithubClient

  import Mock

  @url "https://api.github.com/repos/dummy/repository/collaborators?per_page=100"
  @page_2 "https://api.github.com/repositories/1/collaborators?per_page=100&page=2"
  @params %{repo_owner: "dummy", repo_name: "repository", page_token: ""}

  test "without an ETag, lists every page and returns the first page's ETag" do
    responses = %{
      @url => {200, [{"ETag", "\"new\""}, {"Link", "<#{@page_2}>; rel=\"next\""}], [%{id: 1}]},
      @page_2 => {200, [{"ETag", "\"other\""}], [%{id: 2}]}
    }

    assert {{:ok, {collaborators, [etag: "\"new\""]}}, requests} = list(responses, token: "abc")

    assert Enum.map(collaborators, & &1["id"]) == [1, 2]
    assert Enum.map(requests, &elem(&1, 0)) == [@url, @page_2]
    assert Enum.all?(requests, fn {_, headers} -> header(headers, "If-None-Match") == nil end)
  end

  test "with a current ETag, sends one conditional request and returns no content" do
    responses = %{@url => {304, [], nil}}

    assert {{:ok, {[], [no_content: true]}}, [{@url, headers}]} =
             list(responses, token: "abc", etag: "\"current\"")

    assert header(headers, "If-None-Match") == "\"current\""
    assert header(headers, "Authorization") == "token abc"
  end

  test "with an old ETag, lists every page and returns the new ETag" do
    responses = %{
      @url => {200, [{"ETag", "\"new\""}, {"Link", "<#{@page_2}>; rel=\"next\""}], [%{id: 1}]},
      @page_2 => {200, [], [%{id: 2}]}
    }

    assert {{:ok, {collaborators, [etag: "\"new\""]}}, requests} =
             list(responses, token: "abc", etag: "\"old\"")

    assert Enum.map(collaborators, & &1["id"]) == [1, 2]
    assert Enum.map(requests, &elem(&1, 0)) == [@url, @url, @page_2]
  end

  test "with an ETag, still reports a missing repository" do
    not_found = GRPC.Status.not_found()
    responses = %{@url => {404, [], %{message: "Not Found"}}}

    assert {{:error, %{status: ^not_found}}, _} = list(responses, token: "abc", etag: "\"old\"")
  end

  defp list(responses, opts) do
    test = self()

    request = fn
      _method, "https://api.github.com/rate_limit", _headers, _body, _opts ->
        {:ok, 200, [], Jason.encode!(%{rate: %{remaining: 15_000}})}

      :get, url, headers, _body, _opts ->
        send(test, {:request, url, headers})
        {status, response_headers, body} = Map.fetch!(responses, url)
        {:ok, status, response_headers, if(body, do: Jason.encode!(body), else: "")}
    end

    with_mocks [{:hackney, [:passthrough], request: request, body: fn body, _length -> {:ok, body} end}] do
      {GithubClient.list_repository_collaborators(@params, opts), received_requests()}
    end
  end

  defp received_requests do
    receive do
      {:request, url, headers} -> [{url, headers} | received_requests()]
    after
      0 -> []
    end
  end

  defp header(headers, name) do
    Enum.find_value(headers, fn {key, value} -> if key == name, do: value end)
  end
end
