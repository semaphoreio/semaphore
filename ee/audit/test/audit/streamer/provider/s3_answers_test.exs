defmodule Audit.Streamer.Provider.S3AnswersTest do
  @moduledoc "What is sent to the storage, and what its answers mean."
  use ExUnit.Case

  alias Audit.Streamer
  alias Audit.Streamer.Provider.S3
  alias Support.FakeS3

  @file_name "AuditLog-2018-04-03T11:17:39-2018-04-03T11:17:59.csv"

  test "the request of an upload" do
    server = FakeS3.start({200, ""})
    content = "a,\"b\"\"c\"\r\né\r\n"

    assert {:ok, %{status_code: 200}} = S3.upload(content, FakeS3.config(server), @file_name)

    assert [request] = FakeS3.requests(server)
    assert request.method == "PUT"
    assert URI.decode(request.path) == "/test-bucket/#{@file_name}"
    assert request.body == content
    assert request.headers["host"] == "localhost:#{server.port}"
    assert request.headers["content-length"] == "#{byte_size(content)}"
    assert request.headers["authorization"] =~ "AWS4-HMAC-SHA256 Credential=FAKE-KEY-ID/"
    assert request.headers["authorization"] =~ "/us-east-1/s3/aws4_request"
    refute inspect(request) =~ "fake-secret"

    sum = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
    assert request.headers["x-amz-content-sha256"] == sum
  end

  test "the region is part of the signature" do
    server = FakeS3.start({200, ""})
    config = server |> FakeS3.config() |> Map.put(:region, "eu-west-1")

    assert {:ok, _} = S3.upload("x", config, @file_name)
    assert [request] = FakeS3.requests(server)
    assert request.headers["authorization"] =~ "/eu-west-1/s3/aws4_request"
  end

  # A bucket may be saved together with a folder
  for {bucket, path} <- [
        {"files/folder", "/files/folder/a%3A1.csv"},
        {"files/folder/", "/files/folder/a%3A1.csv"},
        {"files//folder", "/files/folder/a%3A1.csv"},
        {"/files", "/files/a%3A1.csv"},
        {"files.b_1-c", "/files.b_1-c/a%3A1.csv"},
        {"My Files+é", "/My%20Files%2B%C3%A9/a%3A1.csv"},
        {"files%2F", "/files%252F/a%3A1.csv"}
      ] do
    test "the path of a file in #{bucket}" do
      server = FakeS3.start({200, ""})
      config = server |> FakeS3.config() |> Map.put(:bucket_name, unquote(bucket))

      assert {:ok, _} = S3.upload("x", config, "a:1.csv")
      assert {:ok, _} = S3.check_file(config, "a:1.csv")
      assert {:ok, _} = S3.delete_file(config, "a:1.csv")

      assert [{"PUT", unquote(path)}, {"HEAD", unquote(path)}, {"DELETE", unquote(path)}] =
               server |> FakeS3.requests() |> Enum.map(&{&1.method, &1.path})
    end
  end

  test "no connection is kept in use, whatever the answer" do
    for status <- [200, 301, 403, 404], _ <- 1..20 do
      server = FakeS3.start({status, "<Error><Code>AnyCode</Code></Error>"})
      S3.upload("x", FakeS3.config(server), @file_name)
    end

    assert Enum.any?(1..50, fn _ ->
             Process.sleep(20)
             :hackney_pool.get_stats(:default)[:in_use_count] == 0
           end)
  end

  for {status, code, summary} <- [
        {301, "PermanentRedirect", "http_error status=301"},
        {400, "AuthorizationHeaderMalformed",
         "http_error status=400 code=AuthorizationHeaderMalformed"},
        {403, "SignatureDoesNotMatch", "http_error status=403 code=SignatureDoesNotMatch"},
        {404, "NoSuchBucket", "http_error status=404 code=NoSuchBucket"}
      ] do
    test "an upload that is answered with #{status} is an error" do
      body = "<Error><Code>#{unquote(code)}</Code><Message>no</Message></Error>"
      server = FakeS3.start({unquote(status), body})

      assert {:error, error} = S3.upload("x", FakeS3.config(server), @file_name)
      assert Streamer.error_summary(error) == unquote(summary)
      assert length(FakeS3.requests(server)) == 1
    end
  end

  test "an upload is tried again after an error of the storage" do
    {:ok, count} = Agent.start_link(fn -> 0 end)

    server =
      FakeS3.start(fn _request ->
        case Agent.get_and_update(count, &{&1, &1 + 1}) do
          0 -> {500, "<Error><Code>InternalError</Code></Error>"}
          1 -> {503, "<Error><Code>SlowDown</Code></Error>"}
          2 -> :close
          _ -> {200, ""}
        end
      end)

    assert {:ok, _} = S3.upload("x", FakeS3.config(server), @file_name)
    assert length(FakeS3.requests(server)) == 4
  end

  test "a storage that keeps failing is tried ten times" do
    server = FakeS3.start({500, "<Error><Code>InternalError</Code></Error>"})

    assert {:error, error} = S3.upload("x", FakeS3.config(server), @file_name)
    assert Streamer.error_summary(error) == "http_error status=500"
    assert length(FakeS3.requests(server)) == 10
  end

  test "a host that doesn't exist, and one where nobody listens" do
    retries = [max_attempts: 2, base_backoff_in_ms: 1, max_backoff_in_ms: 1]
    config = %{port: 1} |> FakeS3.config() |> Map.put(:retries, retries)

    assert {:error, error} = S3.upload("x", %{config | host: "storage.invalid"}, @file_name)
    assert Streamer.error_summary(error) == "nxdomain"

    assert {:error, error} = S3.upload("x", config, @file_name)
    assert Streamer.error_summary(error) == "econnrefused"
  end
end
