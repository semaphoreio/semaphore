defmodule Notifications.Workers.RequestsTest do
  @moduledoc "The requests as the receiver gets them, from a real web server."

  use Notifications.DataCase

  alias InternalApi.{Organization, Plumber, PlumberWF, Projecthub, RepoProxy, Secrethub}
  alias Notifications.Models.Rule
  alias Notifications.Workers.{Slack, Webhook}

  @secret "s3cret"
  @id ~r/X-Semaphore-Webhook-Id: ([0-9a-f-]{36})/

  @webhook ~S"""
           {"workflow":{"initial_pipeline_id":"p1","id":"w1","created_at":"2023-11-14T22:13:20Z"},"version":"1.0.0",
           "revision":{"tag":TAG,"sender":{"login":"jane","email":"jane@example.com","avatar_url":""},
           "reference_type":"TYPE","reference":"refs/heads/main","pull_request":PULL_REQUEST,
           "commit_sha":"273b85fbebf7a9493af8c4102d40eb059c9fc6e7",
           "commit_message":"Fix é 日本 \u0001\n\nsecond \"line\" 👨‍👩 </b>","branch":BRANCH},
           "repository":{"url":"https://example.com/acme/web","slug":"acme/web"},
           "project":{"name":"web","id":"id-2"},
           "pipeline":{"yaml_file_name":"semaphore.yml","working_directory":".semaphore","stopping_at":null,
           "state":"done","running_at":null,"result_reason":"test","result":"failed","queuing_at":null,
           "pending_at":null,"name":"Büild & Test","id":"p1","error_description":"",
           "done_at":"2023-11-14T22:13:20Z","created_at":"2023-11-14T22:13:20Z"},
           "organization":{"name":"acme","id":"id-1"},
           "blocks":[{"state":"done","result_reason":"test","result":"failed","name":"Unit","jobs":[
           {"status":"finished","result":"failed","name":"a/b","index":1,"id":"j1"}]}]}
           """
           |> String.replace("\n", "")

  @slack ~S"""
         {"username":"Semaphore",
         "icon_url":"https://a.slack-edge.com/7f1a0/plugins/semaphore/assets/service_72.png",
         "channel":CHANNEL,"attachments":[{
         "text":"jane's <https://acme.testing.com/workflows/w1?pipeline_id=p1|Büild & Test> failed —
          <https://example.com/acme/web/commit/273b85fbebf7a9493af8c4102d40eb059c9fc6e7|273b85fbe>
          Fix é 日本 \u0001\n\nsecond \"line\" 👨‍👩 </b> on main",
         "fallback":"jane's <https://acme.testing.com/workflows/w1?pipeline_id=p1|Büild & Test> failed —
          Fix é 日本 \u0001\n\nsecond \"line\" 👨‍👩 </b>",
         "color":"#f75819","author_name":"web"}]}
         """
         |> String.replace("\n", "")

  setup do
    Application.put_env(:notifications, :block_internal_endpoints, false)
    on_exit(fn -> Application.put_env(:notifications, :block_internal_endpoints, true) end)

    GrpcMock.stub(SecretMock, :describe, fn _, _ ->
      variable = %Secrethub.Secret.EnvVar{name: "WEBHOOK_SECRET", value: @secret}

      %Secrethub.DescribeResponse{
        metadata: %Secrethub.ResponseMeta{status: %Secrethub.ResponseMeta.Status{code: :OK}},
        secret: %Secrethub.Secret{data: %Secrethub.Secret.Data{env_vars: [variable]}}
      }
    end)

    :ok
  end

  describe "a webhook" do
    test "for a branch" do
      branch = ~S({"name":"main","commit_range":"a...b"})
      body = webhook(type: "branch", branch: branch)

      url = Support.HttpServer.start()
      assert {:ok, %{status_code: 200}} = publish(url, %{"secret" => "x", "action" => "post"})
      assert_receive {:http_request, request}

      assert String.replace(request, @id, "X-Semaphore-Webhook-Id: ID") ==
               """
               POST /hook?a=b&c=%20d HTTP/1.1\r
               User-Agent: Semaphore-Webhook\r
               X-Semaphore-Webhook-Id: ID\r
               X-Semaphore-Signature-256: #{signature(body)}\r
               Host: #{String.replace(url, "http://", "")}\r
               Content-Type: application/json\r
               Content-Length: #{byte_size(body)}\r
               \r
               #{body}\
               """
    end

    test "for a pull request, a tag, and without a secret" do
      pull_request =
        ~S({"number":"7","name":"p","head_sha":"s","head_repo_slug":"f/web",) <>
          ~S("commit_range":"a...b","branch_name":"x"})

      hook = [git_ref_type: :PR, pr_name: "p", pr_number: "7", pr_sha: "s", pr_slug: "f/web"]
      hook = [{:pr_branch_name, "x"} | hook]

      url = Support.HttpServer.start()
      assert {:ok, _} = publish(url, %{"secret" => "x", "action" => "PUT"}, hook)
      assert_receive {:http_request, request = "PUT /hook" <> _}
      body = webhook(type: "pull_request", pull_request: pull_request)
      assert [head, ^body] = String.split(request, "\r\n\r\n", parts: 2)
      assert head =~ "X-Semaphore-Signature-256: #{signature(body)}"

      hook = [git_ref_type: :TAG, tag_name: "v1"]
      assert {:ok, _} = publish(url, %{"action" => "patch"}, hook)
      assert_receive {:http_request, request = "PATCH /hook" <> _}
      body = webhook(type: "tag", tag: ~S({"name":"v1"}))
      assert [head, ^body] = String.split(request, "\r\n\r\n", parts: 2)
      refute head =~ "Signature"
    end

    test "is sent again, with the same bytes, when no answer comes in time" do
      url = Support.HttpServer.start([:silence])
      settings = %{"secret" => "x", "timeout" => 200, "retries" => 1}

      assert {:ok, %{status_code: 200}} = publish(url, settings)
      assert_receive {:http_request, request}
      assert_receive {:http_request, ^request}
      refute_receive {:http_request, _}
    end

    test "is sent once when the time is over and no retry is left" do
      url = Support.HttpServer.start([:silence])

      assert publish(url, %{"timeout" => 200}) ==
               {:error, %HTTPoison.Error{id: nil, reason: :timeout}}

      assert_receive {:http_request, _}
      refute_receive {:http_request, _}
    end

    test "is sent once when the server answers with an error or a redirect" do
      url = Support.HttpServer.start(["HTTP/1.1 500 Oops\r\ncontent-length: 0\r\n\r\n"])
      assert {:ok, %{status_code: 500}} = publish(url, %{"retries" => 3})

      url =
        Support.HttpServer.start([
          "HTTP/1.1 302 Found\r\nlocation: #{url}/other\r\ncontent-length: 0\r\n\r\n"
        ])

      assert {:ok, %{status_code: 302}} = publish(url, %{"retries" => 3})
      assert_receive {:http_request, _}
      assert_receive {:http_request, _}
      refute_receive {:http_request, _}
    end

    test "is sent once when nobody listens" do
      {:ok, socket} = :gen_tcp.listen(0, [])
      {:ok, port} = :inet.port(socket)
      :gen_tcp.close(socket)

      assert publish("http://127.0.0.1:#{port}", %{"retries" => 3}) ==
               {:error, %HTTPoison.Error{id: nil, reason: :econnrefused}}
    end
  end

  test "a Slack message for no channel and for two" do
    url = Support.HttpServer.start() <> "/services/A/B"
    body = String.replace(@slack, "CHANNEL", "null")

    assert {:ok, %{status_code: 200}} = Slack.publish("1", url, [], data())
    assert_receive {:http_request, request}

    assert request ==
             """
             POST /services/A/B HTTP/1.1\r
             Host: #{URI.parse(url).host}:#{URI.parse(url).port}\r
             User-Agent: hackney/HACKNEY\r
             Content-Type: application/json\r
             Content-Length: #{byte_size(body)}\r
             \r
             #{body}\
             """
             |> String.replace("HACKNEY", to_string(Application.spec(:hackney, :vsn)))

    assert Slack.publish("1", url, ["#dev", "@jane"], data()) == :ok

    for channel <- ["#dev", "@jane"] do
      assert_receive {:http_request, request}
      assert String.ends_with?(request, String.replace(@slack, "CHANNEL", inspect(channel)))
    end
  end

  defp publish(url, settings, hook \\ []) do
    stored = Map.merge(%{"endpoint" => url <> "/hook?a=b&c=%20d", "timeout" => 2_000}, settings)

    Webhook.publish("1", Rule.decode_webhook(stored), data(hook))
  end

  defp signature(body),
    do: :crypto.mac(:hmac, :sha256, @secret, body) |> Base.encode16(case: :lower)

  defp webhook(parts) do
    @webhook
    |> String.replace("TYPE", parts[:type])
    |> String.replace("BRANCH", parts[:branch] || "null")
    |> String.replace("PULL_REQUEST", parts[:pull_request] || "null")
    |> String.replace("TAG", parts[:tag] || "null")
  end

  # As they arrive from the services: encoded and read again
  defp data(hook \\ []) do
    time = %Google.Protobuf.Timestamp{seconds: 1_700_000_000, nanos: 5}

    job = %Plumber.Block.Job{
      job_id: "j1",
      name: "a/b",
      index: 1,
      status: "FINISHED",
      result: "FAILED"
    }

    %{
      organization: %Organization.Organization{org_id: "id-1", org_username: "acme"},
      project: %Projecthub.Project{
        metadata: %Projecthub.Project.Metadata{id: "id-2", name: "web"}
      },
      workflow: %PlumberWF.WorkflowDetails{
        wf_id: "w1",
        initial_ppl_id: "p1",
        created_at: time
      },
      pipeline: %Plumber.Pipeline{
        ppl_id: "p1",
        wf_id: "w1",
        name: "Büild & Test",
        branch_name: "main",
        state: :DONE,
        result: :FAILED,
        result_reason: :TEST,
        yaml_file_name: "semaphore.yml",
        working_directory: ".semaphore",
        created_at: time,
        done_at: time
      },
      hook:
        struct!(
          %RepoProxy.Hook{
            head_commit_sha: "273b85fbebf7a9493af8c4102d40eb059c9fc6e7",
            commit_message: "Fix é 日本 \x01\n\nsecond \"line\" 👨‍👩 </b>",
            repo_host_url: "https://example.com/acme/web",
            repo_slug: "acme/web",
            repo_host_username: "jane",
            repo_host_email: "jane@example.com",
            git_ref_type: :BRANCH,
            git_ref: "refs/heads/main",
            branch_name: "main",
            commit_range: "a...b"
          },
          hook
        ),
      blocks: %Plumber.Block{
        name: "Unit",
        state: :DONE,
        result: :FAILED,
        result_reason: :TEST,
        jobs: [job]
      }
    }
    |> Map.new(fn {name, message = %module{}} ->
      {name, message |> module.encode() |> module.decode()}
    end)
    |> Map.update!(:blocks, &[&1])
  end
end
