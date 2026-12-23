defmodule Audit.ApiAnswersTest do
  @moduledoc "Refused calls, and answers for streams, as a caller sees them."
  use Support.DataCase

  import ExUnit.CaptureLog

  alias GRPC.Status

  alias InternalApi.Audit.{
    AuditService.Stub,
    CreateStreamRequest,
    DescribeStreamRequest,
    DestroyStreamRequest,
    ListRequest,
    ListStreamLogsRequest,
    PaginatedListRequest,
    S3StreamConfig,
    SetStreamStateRequest,
    Stream,
    TestStreamRequest,
    UpdateStreamRequest
  }

  setup do
    {:ok, org_id: Ecto.UUID.generate(), user_id: Ecto.UUID.generate()}
  end

  test "required fields" do
    invalid = Status.invalid_argument()

    assert call(:list, %ListRequest{}) == {invalid, "org_id is required"}
    assert call(:paginated_list, %PaginatedListRequest{}) == {invalid, "org_id is required"}
    assert call(:create_stream, %CreateStreamRequest{}) == {invalid, "user_id required"}
    assert call(:update_stream, %UpdateStreamRequest{}) == {invalid, "user_id required"}
    assert call(:set_stream_state, %SetStreamStateRequest{}) == {invalid, "user_id required"}
  end

  test "a stream needs a bucket, and a key unless the machine has a role", %{org_id: org_id} do
    missing = {Status.invalid_argument(), "bucket name and secret name are required"}

    for config <- [
          %S3StreamConfig{key_id: "id", key_secret: "secret"},
          %S3StreamConfig{bucket: "bucket", key_secret: "secret"},
          %S3StreamConfig{bucket: "bucket", key_id: "id"},
          %S3StreamConfig{type: :INSTANCE_ROLE}
        ] do
      stream = %Stream{org_id: org_id, provider: :S3, s3_config: config}
      assert call(:test_stream, %TestStreamRequest{stream: stream}) == missing
    end
  end

  test "a storage that can't be reached", %{org_id: org_id} do
    retries = [max_attempts: 2, base_backoff_in_ms: 1, max_backoff_in_ms: 1]
    Application.put_env(:ex_aws, :retries, retries)
    on_exit(fn -> Application.delete_env(:ex_aws, :retries) end)

    config = %S3StreamConfig{
      bucket: "bucket",
      key_id: "FAKE-KEY-ID",
      key_secret: "fake-secret",
      host: "storage.invalid"
    }

    stream = %Stream{org_id: org_id, provider: :S3, s3_config: config}

    log =
      capture_log(fn ->
        assert {:ok, answer} = call(:test_stream, %TestStreamRequest{stream: stream})
        assert %{success: false, message: ""} = answer
      end)

    assert log =~ "Unknown error connecting to S3: nxdomain"
    refute log =~ "fake-secret"
  end

  test "a stream that doesn't exist", %{org_id: org_id} do
    assert call(:describe_stream, %DescribeStreamRequest{org_id: org_id}) ==
             {Status.not_found(), "No stream found for org_id: #{org_id}"}

    assert {status, _} = call(:destroy_stream, %DestroyStreamRequest{org_id: org_id})
    assert status == Status.unknown()
  end

  test "an exception is one error in the log, a refused call is none", %{org_id: org_id} do
    refused = fn -> call(:describe_stream, %DescribeStreamRequest{org_id: org_id}) end
    failed = fn -> call(:destroy_stream, %DestroyStreamRequest{org_id: org_id}) end
    unreadable = fn -> call(:describe_stream, %DescribeStreamRequest{org_id: "not an id"}) end

    assert errors(refused) == []
    assert [_] = errors(failed)
    assert [error] = errors(unreadable)
    assert error =~ "Ecto.Query.CastError"
    assert error =~ "cannot be dumped to type :binary_id"
  end

  test "the life of a stream", %{org_id: org_id, user_id: user_id} do
    config = %S3StreamConfig{
      bucket: "bucket é",
      key_id: "FAKE-KEY-ID",
      key_secret: "fake /+= secret",
      host: "",
      region: "eu-west-1",
      type: :USER
    }

    stream = %Stream{org_id: org_id, provider: :S3, s3_config: config, status: :ACTIVE}

    assert {:ok, created} =
             call(:create_stream, %CreateStreamRequest{stream: stream, user_id: user_id})

    assert created.stream == stream
    assert created.meta.updated_by == user_id
    assert created.meta.activity_toggled_by == user_id
    assert created.meta.created_at.seconds > 0

    changed = %{stream | s3_config: %{config | key_secret: "other", region: ""}}

    assert {:ok, updated} =
             call(:update_stream, %UpdateStreamRequest{stream: changed, user_id: user_id})

    assert updated.stream == changed

    pause = %SetStreamStateRequest{org_id: org_id, status: :PAUSED, user_id: user_id}
    assert {:ok, %Google.Protobuf.Empty{}} = call(:set_stream_state, pause)

    assert {:ok, described} = call(:describe_stream, %DescribeStreamRequest{org_id: org_id})
    assert described.stream == %{changed | status: :PAUSED}

    assert {:ok, _} = call(:destroy_stream, %DestroyStreamRequest{org_id: org_id})

    assert {5, _} = call(:describe_stream, %DescribeStreamRequest{org_id: org_id})
  end

  test "the logs of a stream, newest first and without page tokens", %{org_id: org_id} do
    for i <- 1..3 do
      {:ok, _} =
        Audit.Streamer.Log.create(%{
          org_id: org_id,
          streamed_at: DateTime.from_unix!(100 + i),
          provider: 0,
          file_name: "file #{i}",
          file_size: i,
          errors: if(i == 2, do: " no access "),
          first_event_timestamp: DateTime.from_unix!(i),
          last_event_timestamp: DateTime.from_unix!(10 + i)
        })
    end

    assert {:ok, answer} =
             call(:list_stream_logs, %ListStreamLogsRequest{org_id: org_id, page_size: 2})

    assert %{next_page_token: "", previous_page_token: ""} = answer

    assert for(log <- answer.stream_logs, do: {log.file_name, log.file_size, log.error_message}) ==
             [{"file 3", 3, ""}, {"file 2", 2, " no access "}]

    assert [%{timestamp: %{seconds: 103, nanos: 0}} = log | _] = answer.stream_logs
    assert {log.first_event_timestamp.seconds, log.last_event_timestamp.seconds} == {3, 13}
  end

  # The server may write to the log after it has answered
  defp errors(call) do
    log =
      capture_log([format: "<$level> $message", level: :error], fn ->
        assert {status, _} = call.()
        assert status != :ok
        Process.sleep(100)
      end)

    ~r/<error>/ |> Regex.split(log) |> tl()
  end

  defp call(name, request) do
    {:ok, channel} = GRPC.Stub.connect("localhost:50051")

    case apply(Stub, name, [channel, request]) do
      {:ok, answer} -> {:ok, answer}
      {:error, error} -> {error.status, error.message}
    end
  end
end
