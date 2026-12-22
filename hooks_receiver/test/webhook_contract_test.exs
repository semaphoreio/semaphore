defmodule HooksReceiver.WebhookContractTest do
  @moduledoc """
  Sends webhooks over HTTP and reads what lands on the broker, with the repository and
  organization services answering over gRPC. Nothing inside the service is replaced.
  """

  use ExUnit.Case

  import ExUnit.CaptureLog

  alias InternalApi.Hooks.ReceivedWebhook
  alias InternalApi.Organization.{DescribeResponse, Organization, OrganizationService}
  alias InternalApi.ResponseStatus

  @exchange "received_webhooks_exchange"
  @grpc_port 50_052
  @push ~s({"object_kind":"push","ref":"refs/heads/main"})

  setup_all do
    GrpcMock.defmock(OrganizationMock, for: OrganizationService.Service)
    services = [RepositoryMock, LicenseMock, OrganizationMock]
    GRPC.Server.start(services, @grpc_port)

    on_exit(fn ->
      GRPC.Server.stop(services)
      delete_queues_of_other_tests()
    end)
  end

  setup do
    put_system_env("INTERNAL_API_URL_ORGANIZATION", "localhost:#{@grpc_port}")

    GrpcMock.stub(RepositoryMock, :describe, fn request, _stream ->
      %InternalApi.Repository.DescribeResponse{
        repository: %InternalApi.Repository.Repository{
          id: request.repository_id,
          project_id: "project-of-" <> request.repository_id
        }
      }
    end)

    stub_organization(fn request -> organization(request.org_id, false) end)

    {:ok, connection} = AMQP.Connection.open(System.get_env("RABBITMQ_URL"))
    {:ok, channel} = AMQP.Channel.open(connection)

    # The broker refuses this call when the arguments differ from the ones the service uses.
    :ok = AMQP.Exchange.declare(channel, @exchange, :direct, durable: true)
    {:ok, %{queue: queue}} = AMQP.Queue.declare(channel, "", exclusive: true)

    for key <- ["bitbucket", "gitlab", "git"] do
      :ok = AMQP.Queue.bind(channel, queue, @exchange, routing_key: key)
    end

    on_exit(fn -> AMQP.Connection.close(connection) end)

    {:ok, channel: channel, queue: queue}
  end

  describe "a published message" do
    test "has only the expected properties", context do
      assert {200, "Webhook received."} = post("/gitlab?id=repo", @push, gitlab())

      {_payload, meta} = receive_message(context)

      assert meta.exchange == @exchange
      assert meta.routing_key == "gitlab"
      assert meta.persistent == true
      assert meta.redelivered == false

      for property <- [
            :content_type,
            :content_encoding,
            :headers,
            :priority,
            :correlation_id,
            :reply_to,
            :expiration,
            :message_id,
            :timestamp,
            :type,
            :user_id,
            :app_id
          ] do
        assert {property, meta[property]} == {property, :undefined}
      end
    end

    test "carries every field of the webhook", context do
      before = DateTime.utc_now()

      assert {200, _} =
               post("/gitlab?id=repo", @push, [{"X-Gitlab-Token", "token"} | gitlab()])

      {payload, _meta} = receive_message(context)
      message = ReceivedWebhook.decode(payload)

      assert %ReceivedWebhook{
               repository_id: "repo",
               project_id: "project-of-repo",
               organization_id: "org",
               webhook_signature: "token",
               webhook: ~s({"id":"repo","object_kind":"push","ref":"refs/heads/main"}),
               webhook_raw_payload: @push
             } = message

      assert ReceivedWebhook.encode(message) == payload

      received_at = message.received_at.seconds * 1_000_000 + div(message.received_at.nanos, 1000)
      assert rem(message.received_at.nanos, 1000) == 0

      assert received_at in DateTime.to_unix(before, :microsecond)..DateTime.to_unix(
               DateTime.utc_now(),
               :microsecond
             )
    end

    test "is routed by the provider", context do
      assert {200, _} = post("/bitbucket?id=repo", @push, bitbucket())
      assert {_, %{routing_key: "bitbucket"}} = receive_message(context)

      assert {200, _} = post("/git?id=repo", @push, org())
      assert {_, %{routing_key: "git"}} = receive_message(context)
    end

    test "keeps the raw payload and the values of the webhook", context do
      raw =
        ~s({ "text" : "ž 日本 🚀 \\u017e \\/ <&>",\r\n "big": 123456789012345678901234567890,) <>
          ~s( "float": 1.0, "small": 1e-7, "none": null, "list": [[], {}, true, "\\n"] }\n)

      assert {200, _} = post("/gitlab?id=repo", raw, gitlab())

      {payload, _meta} = receive_message(context)
      message = ReceivedWebhook.decode(payload)

      assert message.webhook_raw_payload == raw

      assert JSON.decode!(message.webhook) == %{
               "id" => "repo",
               "text" => "ž 日本 🚀 ž / <&>",
               "big" => 123_456_789_012_345_678_901_234_567_890,
               "float" => 1.0,
               "small" => 1.0e-7,
               "none" => nil,
               "list" => [[], %{}, true, "\n"]
             }
    end

    test "is made from a form body", context do
      raw = "payload=%7B%22a%22%3A1%7D&x[]=1&x[]=2&name=a+b"
      form = {"Content-Type", "application/x-www-form-urlencoded"}

      assert {200, _} = post("/gitlab?id=repo", raw, [form | gitlab()])

      {payload, _meta} = receive_message(context)
      message = ReceivedWebhook.decode(payload)

      assert message.webhook_raw_payload == raw

      assert JSON.decode!(message.webhook) == %{
               "id" => "repo",
               "payload" => ~s({"a":1}),
               "x" => ["1", "2"],
               "name" => "a b"
             }
    end

    test "prefers the signature over the token", context do
      headers = [{"X-Gitlab-Token", "token"}, {"X-Hub-Signature", "signature"} | gitlab()]

      assert {200, _} = post("/gitlab?id=repo", @push, headers)
      assert webhook_signature(context) == "signature"

      assert {200, _} = post("/gitlab?id=repo", @push, gitlab())
      assert webhook_signature(context) == ""
    end

    test "is published for bodies of up to 8 MB", context do
      for size <- [1_500_000, 7_900_000] do
        raw = ~s({"a":") <> String.duplicate("x", size - 8) <> ~s("})

        assert {200, _} = post("/gitlab?id=repo", raw, gitlab())

        {payload, _meta} = receive_message(context)
        assert ReceivedWebhook.decode(payload).webhook_raw_payload == raw
      end
    end

    test "is published for a body with many commits", context do
      raw = body_with_commits(25_000)
      assert byte_size(raw) in 1_800_000..2_000_000

      assert {200, _} = post("/gitlab?id=repo", raw, gitlab())

      {payload, _meta} = receive_message(context)
      assert ReceivedWebhook.decode(payload).webhook_raw_payload == raw
    end
  end

  describe "nothing is published" do
    test "for a body over the decoding limit, and the next one is accepted", context do
      raw = body_with_commits(100_000)
      assert byte_size(raw) in 7_000_000..8_000_000

      assert_refused_as_too_large("/gitlab?id=repo", raw, gitlab(), context)
    end

    test "for a body over the length limit, and the next one is accepted", context do
      raw = body_with_commits(113_000)
      assert byte_size(raw) in 8_100_000..8_900_000

      assert_refused_as_too_large("/gitlab?id=repo", raw, gitlab(), context)
    end

    test "for a form over the length limit, and the next one is accepted", context do
      raw = "payload=" <> String.duplicate("0123456789abcdef", 100_000)
      headers = [{"Content-Type", "application/x-www-form-urlencoded"} | gitlab()]

      assert_refused_as_too_large("/gitlab?id=repo", raw, headers, context)
    end

    test "for an event that isn't supported", context do
      headers = [{"X-Gitlab-Event", "Pipeline Hook"} | org()]
      assert {404, "oops"} = post("/gitlab?id=repo", @push, headers)
      refute_message(context)
    end

    test "without an organization or a repository", context do
      assert {404, "oops"} = post("/gitlab?id=repo", @push, [{"X-Gitlab-Event", "Push Hook"}])
      assert {404, "oops"} = post("/gitlab", @push, gitlab())
      refute_message(context)
    end

    test "for a suspended organization", context do
      stub_organization(fn request -> organization(request.org_id, true) end)
      assert {404, "oops"} = post("/gitlab?id=repo", @push, gitlab())
      refute_message(context)
    end

    test "for an organization that isn't found", context do
      stub_organization(fn _request ->
        %DescribeResponse{status: %ResponseStatus{code: :BAD_PARAM, message: "not found"}}
      end)

      assert {404, "oops"} = post("/gitlab?id=repo", @push, gitlab())

      stub_organization(fn _request ->
        raise GRPC.RPCError, status: :not_found, message: "not found"
      end)

      assert {404, "oops"} = post("/gitlab?id=repo", @push, gitlab())
      refute_message(context)
    end

    test "when a service doesn't answer in 3 seconds", context do
      stub_organization(fn request ->
        Process.sleep(4_000)
        organization(request.org_id, false)
      end)

      started = System.monotonic_time(:millisecond)
      assert {404, "oops"} = post("/gitlab?id=repo", @push, gitlab())
      elapsed = System.monotonic_time(:millisecond) - started
      assert elapsed in 2_900..3_900
      refute_message(context)
    end

    test "when a service is down", context do
      put_system_env("INTERNAL_API_URL_ORGANIZATION", "localhost:1")
      assert {404, "oops"} = post("/gitlab?id=repo", @push, gitlab())
      refute_message(context)
    end

    test "for a body that isn't valid JSON", context do
      assert {status, _} = post("/gitlab?id=repo", ~s({"a":), gitlab())
      assert status >= 400
      refute_message(context)
    end

    test "when publishing is turned off", context do
      put_system_env("PUBLISH_TO_RABBIT", "false")
      assert {200, "Webhook received."} = post("/gitlab?id=repo", @push, gitlab())
      refute_message(context)
    end
  end

  test "the sender gets an error when the broker is not reachable, without credentials in the log" do
    put_system_env("RABBITMQ_URL", "amqp://user:s3cr3t@localhost:1")

    log =
      capture_log(fn ->
        assert {500, _} = post("/gitlab?id=repo", @push, gitlab())
        Process.sleep(200)
      end)

    assert log =~ "econnrefused"
    refute log =~ "s3cr3t"
  end

  defp assert_refused_as_too_large(path, raw, headers, context) do
    log =
      capture_log(fn ->
        assert {500, _} = post(path, raw, headers)
        refute_message(context)
      end)

    assert log =~ "RequestTooLargeError"
    refute log =~ "0123456789abcdef"

    assert {200, _} = post("/gitlab?id=repo", @push, gitlab())
    {payload, _meta} = receive_message(context)
    assert ReceivedWebhook.decode(payload).webhook_raw_payload == @push
  end

  defp body_with_commits(count) do
    commit = ~s({"id":"0123456789abcdef","message":"change","added":["a.ex"],"removed":[]})
    ~s({"commits":[) <> Enum.map_join(1..count, ",", fn _ -> commit end) <> "]}"
  end

  defp org, do: [{"X-Semaphore-Org-Id", "org"}]
  defp gitlab, do: [{"X-Gitlab-Event", "Push Hook"} | org()]
  defp bitbucket, do: [{"X-Event-Key", "repo:push"} | org()]

  defp post(path, body, headers) do
    headers =
      if List.keymember?(headers, "Content-Type", 0),
        do: headers,
        else: [{"Content-Type", "application/json"} | headers]

    {:ok, response} =
      HTTPoison.post("localhost:4000" <> path, body, headers, recv_timeout: 20_000)

    {response.status_code, response.body}
  end

  defp stub_organization(fun) do
    GrpcMock.stub(OrganizationMock, :describe, fn request, _stream -> fun.(request) end)
  end

  defp organization(id, suspended) do
    %DescribeResponse{
      status: %ResponseStatus{code: :OK},
      organization: %Organization{org_id: id, suspended: suspended}
    }
  end

  defp webhook_signature(context) do
    {payload, _meta} = receive_message(context)
    ReceivedWebhook.decode(payload).webhook_signature
  end

  defp receive_message(context, attempts \\ 50) do
    case AMQP.Basic.get(context.channel, context.queue, no_ack: true) do
      {:ok, payload, meta} ->
        {payload, meta}

      {:empty, _} when attempts > 0 ->
        Process.sleep(20)
        receive_message(context, attempts - 1)

      {:empty, _} ->
        flunk("no message was published")
    end
  end

  # The durable queues of the router tests receive every message published here. Left behind,
  # these messages would delay the ones that the router tests wait for.
  defp delete_queues_of_other_tests do
    {:ok, connection} = AMQP.Connection.open(System.get_env("RABBITMQ_URL"))
    {:ok, channel} = AMQP.Channel.open(connection)

    for queue <- ["test-service.bitbucket", "test-service.gitlab"] do
      {:ok, _} = AMQP.Queue.delete(channel, queue)
    end

    AMQP.Connection.close(connection)
  end

  defp refute_message(context) do
    Process.sleep(200)
    assert {:empty, _} = AMQP.Basic.get(context.channel, context.queue, no_ack: true)
  end

  defp put_system_env(name, value) do
    previous = System.get_env(name)
    System.put_env(name, value)

    on_exit(fn ->
      if previous, do: System.put_env(name, previous), else: System.delete_env(name)
    end)
  end
end
