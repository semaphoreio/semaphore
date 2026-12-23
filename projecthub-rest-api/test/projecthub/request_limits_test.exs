defmodule Projecthub.RequestLimitsTest do
  use ExUnit.Case

  @moduletag capture_log: true

  @url "http://localhost:4000/is_alive"
  @unknown_url "http://localhost:4000/unknown"

  test "a header of 4000 bytes is accepted, one of 5000 bytes is refused" do
    assert get(@url, [{"x-long", String.duplicate("a", 4000)}]).status_code == 200
    assert get(@url, [{"x-long", String.duplicate("a", 5000)}]).status_code == 431
  end

  test "a request line of 7000 bytes is accepted, one of 9000 bytes is refused" do
    assert get(@url <> "?a=" <> String.duplicate("a", 7000)).status_code == 200
    assert get(@url <> "?a=" <> String.duplicate("a", 9000)).status_code == 414
  end

  test "a body of 7.9 MB is read, one of 8.1 MB is refused" do
    assert post(~s({"a":"#{String.duplicate("a", 7_900_000)}"})) == 404
    assert post(~s({"a":"#{String.duplicate("a", 8_100_000)}"})) == 500
  end

  test "a list of 50,000 entries is read" do
    assert post(~s({"a":[#{String.duplicate(~s({"a":1},), 50_000)}1]})) == 404
  end

  # 404 means that the body was accepted.
  defp post(body) do
    HTTPoison.post!(@unknown_url, body, [{"content-type", "application/json"}]).status_code
  end

  defp get(url, headers \\ []), do: HTTPoison.get!(url, headers)
end
