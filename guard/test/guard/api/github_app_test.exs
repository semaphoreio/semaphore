defmodule Guard.Api.GithubAppTest do
  use ExUnit.Case, async: false

  describe "fetch/1" do
    setup do
      Guard.Mocks.GithubAppApi.github_app_api()
      :ok
    end

    test "converts a well-formed manifest code" do
      assert {:ok, %{slug: "test-gh-app", app_id: "100"}} =
               Guard.Api.GithubApp.fetch(Guard.Mocks.GithubAppApi.code())
    end

    test "refuses a code that would change the request path or line, without a request" do
      for code <- [
            "",
            "abc\r\nX-Injected: 1",
            "abc\n",
            "abc/../user",
            "..",
            "abc?x=1",
            "abc#frag",
            "abc%2F",
            "abc def",
            "ab\u0000c",
            nil,
            123
          ] do
        assert {:error, "Invalid GitHub App manifest code"} = Guard.Api.GithubApp.fetch(code)
      end
    end
  end
end
