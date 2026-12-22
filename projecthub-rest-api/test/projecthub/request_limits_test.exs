defmodule Projecthub.RequestLimitsTest do
  use ExUnit.Case

  @url "http://localhost:4000/is_alive"

  test "a header of 4000 bytes is accepted, one of 5000 bytes is refused" do
    assert get(@url, [{"x-long", String.duplicate("a", 4000)}]).status_code == 200
    assert get(@url, [{"x-long", String.duplicate("a", 5000)}]).status_code == 431
  end

  test "a request line of 7000 bytes is accepted, one of 9000 bytes is refused" do
    assert get(@url <> "?a=" <> String.duplicate("a", 7000)).status_code == 200
    assert get(@url <> "?a=" <> String.duplicate("a", 9000)).status_code == 414
  end

  defp get(url, headers \\ []), do: HTTPoison.get!(url, headers)
end
