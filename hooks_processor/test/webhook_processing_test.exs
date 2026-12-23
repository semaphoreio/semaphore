defmodule HooksProcessor.WebhookProcessingTest do
  @moduledoc """
  One webhook on its whole way: from the queue, through the worker, to the workflow.
  """

  use ExUnit.Case

  alias HooksProcessor.Hooks.Model.HooksQueries
  alias HooksProcessor.Hooks.Processing.WorkersSupervisor
  alias InternalApi.{Branch, PlumberWF, Projecthub, Repository, User}
  alias InternalApi.Hooks.ReceivedWebhook

  @grpc_port 20_061
  @runaway_pattern "/^(([a-z])+.)+[A-Z]([a-z])+$/"

  setup_all do
    mocks = [
      BranchServiceMock,
      ProjectHubServiceMock,
      RepositoryServiceMock,
      UserServiceMock,
      WorkflowServiceMock
    ]

    settings =
      for key <- [
            :branch_api_grpc_url,
            :plumber_grpc_url,
            :projecthub_grpc_url,
            :repository_grpc_url,
            :user_api_grpc_url,
            :webhook_provider
          ] do
        {key, Application.get_env(:hooks_processor, key)}
      end

    for {key, _value} <- settings, key != :webhook_provider do
      Application.put_env(:hooks_processor, key, "localhost:#{@grpc_port}")
    end

    GRPC.Server.start(mocks, @grpc_port)

    on_exit(fn ->
      GRPC.Server.stop(mocks)
      Test.Helpers.wait_until_stopped(mocks)
      for {key, value} <- settings, do: Application.put_env(:hooks_processor, key, value)
    end)
  end

  setup do
    Test.Helpers.truncate_db()
    start_supervised!(WorkersSupervisor)
    test = self()

    GrpcMock.stub(RepositoryServiceMock, :verify_webhook_signature, fn _request, _stream ->
      %Repository.VerifyWebhookSignatureResponse{valid: true}
    end)

    GrpcMock.stub(UserServiceMock, :describe_by_email, fn _request, _stream -> %User.User{} end)
    GrpcMock.stub(UserServiceMock, :describe_by_repository_provider, fn _request, _stream -> %User.User{} end)

    GrpcMock.stub(BranchServiceMock, :find_or_create, fn request, _stream ->
      %Branch.FindOrCreateResponse{
        branch: %Branch.Branch{id: UUID.uuid4(), name: request.name},
        status: %InternalApi.ResponseStatus{code: :OK}
      }
    end)

    GrpcMock.stub(WorkflowServiceMock, :schedule, fn request, _stream ->
      send(test, {:scheduled, request.hook_id, request.label})

      %PlumberWF.ScheduleResponse{
        wf_id: UUID.uuid4(),
        ppl_id: UUID.uuid4(),
        status: %InternalApi.Status{code: :OK}
      }
    end)

    :ok
  end

  for {provider, pattern} <- [{"git", "/^[\\w-.]+$/"}, {"gitlab", "/^[\\w-.]+$/"}, {"bitbucket", "/.*/"}] do
    test "#{provider}: a branch and a tag that match #{pattern} are built once" do
      allow([unquote(pattern)])

      for type <- [:branch, :tag] do
        hook = process(unquote(provider), type, "v1.2-x")

        assert {"launching", "OK"} == {hook.state, hook.result}
        assert_received {:scheduled, id, "v1.2-x"}
        assert id == hook.id
        refute_received {:scheduled, _, _}
      end
    end

    test "#{provider}: a branch and a tag that take a pattern too many steps aren't built" do
      allow([@runaway_pattern])

      for {type, state} <- [branch: "whitelist_branch", tag: "whitelist_tag"] do
        hook = process(unquote(provider), type, String.duplicate("a", 40))

        assert {state, "OK"} == {hook.state, hook.result}
        refute_received {:scheduled, _, _}
      end
    end
  end

  test "one webhook takes three queries on its way from the queue to the workflow" do
    allow([])
    test = self()

    :telemetry.attach(
      "queries",
      [:hooks_processor, :ecto_repo, :query],
      fn _event, _times, %{query: query}, _config -> send(test, {:query, query |> String.split() |> hd()}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("queries") end)
    Application.put_env(:hooks_processor, :webhook_provider, "git")

    message = %ReceivedWebhook{
      received_at: %Google.Protobuf.Timestamp{seconds: 1_700_000_000},
      webhook: JSON.encode!(Support.GitHooks.branch()),
      repository_id: UUID.uuid4(),
      project_id: UUID.uuid4(),
      organization_id: UUID.uuid4(),
      webhook_raw_payload: "{}"
    }

    Tackle.publish(ReceivedWebhook.encode(message), %{
      url: Application.get_env(:hooks_processor, :amqp_url),
      exchange: "received_webhooks_exchange",
      routing_key: "test"
    })

    assert_receive {:scheduled, id, "master"}, 5_000

    for query <- ["INSERT", "SELECT", "UPDATE"], do: assert_receive({:query, ^query}, 5_000)
    refute_receive {:query, _}, 500
    assert {:ok, %{state: "launching", result: "OK"}} = HooksQueries.get_by_id(id)
  end

  defp allow(patterns) do
    whitelist = %Projecthub.Project.Spec.Repository.Whitelist{branches: patterns, tags: patterns}

    GrpcMock.stub(ProjectHubServiceMock, :describe, fn request, _stream ->
      %Projecthub.DescribeResponse{
        metadata: %Projecthub.ResponseMeta{status: %Projecthub.ResponseMeta.Status{code: :OK}},
        project: %Projecthub.Project{
          metadata: %Projecthub.Project.Metadata{id: request.id},
          spec: %Projecthub.Project.Spec{
            repository: %Projecthub.Project.Spec.Repository{
              pipeline_file: ".semaphore/semaphore.yml",
              run_on: [:BRANCHES, :TAGS],
              whitelist: whitelist
            }
          }
        }
      }
    end)
  end

  defp process(provider, type, name) do
    Application.put_env(:hooks_processor, :webhook_provider, provider)

    assert {:ok, hook} =
             HooksQueries.insert(%{
               received_at: DateTime.utc_now(),
               webhook: webhook(provider, type, name),
               repository_id: UUID.uuid4(),
               project_id: UUID.uuid4(),
               organization_id: UUID.uuid4(),
               provider: provider
             })

    assert {:ok, pid} = WorkersSupervisor.start_worker_for_webhook(hook.id)
    Test.Helpers.wait_for_worker_to_finish(pid, 15_000)
    assert {:ok, hook} = HooksQueries.get_by_id(hook.id)

    hook
  end

  defp webhook("git", :branch, name), do: %{Support.GitHooks.branch() | "reference" => "refs/heads/" <> name}
  defp webhook("git", :tag, name), do: %{Support.GitHooks.tag() | "reference" => "refs/tags/" <> name}
  defp webhook("gitlab", :branch, name), do: %{Support.GitlabHooks.push_commit() | "ref" => "refs/heads/" <> name}
  defp webhook("gitlab", :tag, name), do: %{Support.GitlabHooks.tag_push() | "ref" => "refs/tags/" <> name}
  defp webhook("bitbucket", :branch, name), do: rename(Support.BitbucketHooks.push_commit(), name)
  defp webhook("bitbucket", :tag, name), do: rename(Support.BitbucketHooks.push_annoted_tag(), name)

  defp rename(webhook, name), do: put_in(webhook, ["push", "changes", Access.at(0), "new", "name"], name)
end
