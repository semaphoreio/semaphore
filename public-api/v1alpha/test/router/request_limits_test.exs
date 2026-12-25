defmodule Router.RequestLimitsTest do
  use ExUnit.Case

  import Test.PipelinesClient, only: [url: 0]

  @moduletag capture_log: true

  test "a header of 4000 bytes is accepted, one of 5000 bytes is refused" do
    assert get("/health_check/ping", [{"x-long", String.duplicate("a", 4000)}]) == 200
    assert get("/health_check/ping", [{"x-long", String.duplicate("a", 5000)}]) == 431
  end

  test "a request line of 8000 bytes is accepted, one of 9500 bytes is refused" do
    assert get("/health_check/ping?a=" <> String.duplicate("a", 8000)) == 200
    assert get("/health_check/ping?a=" <> String.duplicate("a", 9500)) == 414
  end

  test "a JSON body of 7.9 MB is read, one of 9 MB is refused" do
    assert post(~s({"a":"#{String.duplicate("a", 7_900_000)}"}), "application/json") == 404
    assert post(~s({"a":"#{String.duplicate("a", 9_000_000)}"}), "application/json") == 413
  end

  test "a JSON list of 50,000 entries is read" do
    body = ~s({"a":[#{String.duplicate(~s({"a":1},), 50_000)}1]})
    assert post(body, "application/json") == 404
  end

  test "a form with files can have more than a JSON body, in a field and in a file" do
    text = String.duplicate("a", 20_000_000)

    assert post(part(~s(name="a"), text), "multipart/form-data; boundary=x") == 404
    assert post(part(~s(name="a"; filename="a"), text), "multipart/form-data; boundary=x") == 404
  end

  defp part(disposition, text),
    do: [
      "--x\r\ncontent-disposition: form-data; ",
      disposition,
      "\r\n\r\n",
      text,
      "\r\n--x--\r\n"
    ]

  # There is no such route, so 404 means that the body was accepted.
  defp post(body, type) do
    HTTPoison.post!(url() <> "/unknown", body, [{"content-type", type}], recv_timeout: 30_000).status_code
  end

  defp get(path, headers \\ []), do: HTTPoison.get!(url() <> path, headers).status_code
end
