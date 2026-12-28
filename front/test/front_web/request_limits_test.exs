defmodule FrontWeb.RequestLimitsTest do
  use ExUnit.Case

  @moduletag capture_log: true

  @form "application/x-www-form-urlencoded"
  @with_files "multipart/form-data; boundary=x"

  test "a header of 8000 bytes is accepted, one of 10,000 bytes is refused" do
    assert get("/is_alive", [{"x-long", String.duplicate("a", 8000)}]) == 200
    assert get("/is_alive", [{"x-long", String.duplicate("a", 10_000)}]) == 431
  end

  test "a request line of 8000 bytes is accepted, one of 9500 bytes is refused" do
    assert get("/is_alive?a=" <> String.duplicate("a", 8000)) == 200
    assert get("/is_alive?a=" <> String.duplicate("a", 9500)) == 414
  end

  test "a form of 9.9 MB is read, one of 11 MB is refused" do
    assert post("a=" <> String.duplicate("a", 9_900_000), @form) == 404
    assert post("a=" <> String.duplicate("a", 11_000_000), @form) == 413
  end

  test "a JSON body of 7.9 MB is read, one of 9 MB is refused" do
    assert post(~s({"a":"#{String.duplicate("a", 7_900_000)}"}), "application/json") == 404
    assert post(~s({"a":"#{String.duplicate("a", 9_000_000)}"}), "application/json") == 413
  end

  test "a form with files of 7.9 MB is read, in a field and in a file, one of 9 MB is refused" do
    for disposition <- [~s(name="a"), ~s(name="a"; filename="a")] do
      assert post(part(disposition, String.duplicate("a", 7_900_000)), @with_files) == 404
      assert post(part(disposition, String.duplicate("a", 9_000_000)), @with_files) == 413
    end
  end

  test "a list of 50,000 entries is read, and a form of 9,000 fields" do
    body = ~s({"a":[#{String.duplicate(~s({"a":1},), 50_000)}1]})
    assert post(body, "application/json") == 404
    assert post(String.duplicate("a[]=1&", 9_000), @form) == 404
  end

  defp part(disposition, text),
    do: "--x\r\ncontent-disposition: form-data; #{disposition}\r\n\r\n#{text}\r\n--x--\r\n"

  # There is no such route, so 404 means that the body was accepted.
  defp post(body, type),
    do: request(:post, "/no/such/route/here", body, [{"content-type", type}])

  defp get(path, headers \\ []), do: request(:get, path, "", headers)

  # Without the pool, because the connection of a refused request can't be used again.
  defp request(method, path, body, headers) do
    options = [recv_timeout: 30_000, hackney: [pool: false]]

    HTTPoison.request!(method, "http://localhost:4001" <> path, body, headers, options).status_code
  end
end
