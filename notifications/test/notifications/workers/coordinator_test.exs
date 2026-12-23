defmodule Notifications.Workers.CoordinatorTest do
  use Notifications.DataCase
  import Mock

  alias Notifications.Workers.Coordinator.PipelineFinished
  alias Notifications.Workers.Slack
  alias Notifications.Models.{Rule, Notification, Pattern}
  alias Notifications.Repo

  @pipeline_id Ecto.UUID.generate()
  @project_id Ecto.UUID.generate()
  @org_id Ecto.UUID.generate()
  @hook_id Ecto.UUID.generate()
  @creator_id Ecto.UUID.generate()
  @slack_endpoint "https://hooks.slack.com/services/TEST"
  @webhook_endpoint "https://example.com/semaphore-webhook"

  setup do
    mock_grpc_services()
    :ok
  end

  describe ".handle_message" do
    test "when notification creator has access to the project" do
      add_notification_with_rule_and_patterns()
      authorize_everything()

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        pipeline_event = InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
        message = InternalApi.Plumber.PipelineEvent.encode(pipeline_event)

        assert PipelineFinished.handle_message(message)
        assert_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when notification creator doesn't have access to the project" do
      add_notification_with_rule_and_patterns()

      with_mock Slack, publish: fn _, _, _, _ -> :error end do
        pipeline_event = InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
        message = InternalApi.Plumber.PipelineEvent.encode(pipeline_event)

        assert PipelineFinished.handle_message(message)
        assert_not_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when notification has empty creator_id" do
      setup_notification_with_empty_creator()

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        pipeline_event = InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
        message = InternalApi.Plumber.PipelineEvent.encode(pipeline_event)

        assert PipelineFinished.handle_message(message)
        assert_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when hook is a tag event with matching tag pattern" do
      add_notification_with_tag_patterns()
      authorize_everything()
      mock_tag_hook("v1.0.0")

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        pipeline_event = InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
        message = InternalApi.Plumber.PipelineEvent.encode(pipeline_event)

        assert PipelineFinished.handle_message(message)
        assert_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when hook is a tag event with non-matching tag pattern" do
      add_notification_with_tag_patterns()
      authorize_everything()
      mock_tag_hook("hotfix-123")

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        pipeline_event = InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
        message = InternalApi.Plumber.PipelineEvent.encode(pipeline_event)

        assert PipelineFinished.handle_message(message)
        assert_not_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when hook is a tag event with branch patterns - should ignore branch filtering" do
      add_notification_with_branch_and_tag_patterns()
      authorize_everything()
      mock_tag_hook("v1.0.0")

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        pipeline_event = InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
        message = InternalApi.Plumber.PipelineEvent.encode(pipeline_event)

        assert PipelineFinished.handle_message(message)
        # Should trigger despite branch_name being "refs/tags/v1.0.0" which doesn't match "master"
        assert_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when hook is a regular branch event - should work normally" do
      add_notification_with_branch_and_tag_patterns()
      authorize_everything()
      mock_branch_hook("master")

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        pipeline_event = InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
        message = InternalApi.Plumber.PipelineEvent.encode(pipeline_event)

        assert PipelineFinished.handle_message(message)
        assert_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when hook is a pull request event - matches the pull request branch" do
      add_notification_with_branch_and_tag_patterns()
      authorize_everything()
      mock_pipeline(branch_name: "pull-request-12")
      mock_pr_hook("master")

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        assert PipelineFinished.handle_message(pipeline_finished_message())
        assert_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when the project is not found - acknowledges the event without notifying" do
      add_notification_with_rule_and_patterns()
      authorize_everything()
      mock_project_not_found()

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        assert PipelineFinished.handle_message(pipeline_finished_message())
        assert_not_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when the project lookup fails for another reason - raises so the event is retried" do
      add_notification_with_rule_and_patterns()
      authorize_everything()
      mock_project_status(:FAILED_PRECONDITION)

      with_mock Slack, publish: fn _, _, _, _ -> :ok end do
        assert_raise CaseClauseError, fn ->
          PipelineFinished.handle_message(pipeline_finished_message())
        end

        assert_not_called(Slack.publish(:_, :_, :_, :_))
      end
    end

    test "when the pipeline has no hook id - notifies without looking up the hook" do
      add_notification_with_rule_and_patterns()
      authorize_everything()
      mock_pipeline(hook_id: "")

      test_pid = self()

      GrpcMock.stub(RepoProxyMock, :describe, fn _, _ ->
        send(test_pid, :hook_lookup)

        InternalApi.RepoProxy.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: :BAD_PARAM)
        )
      end)

      with_mock Slack, publish: fn _, _, _, data -> send(test_pid, {:hook, data.hook}) end do
        assert PipelineFinished.handle_message(pipeline_finished_message())
      end

      assert_received {:hook, nil}
      refute_received :hook_lookup
    end

    test "when the hook is not found - builds Slack and webhook messages from the pipeline" do
      add_notification_with_slack_and_webhook()
      authorize_everything()
      allow_any_endpoint()
      mock_hook_not_found()

      mock_pipeline(
        branch_name: "nightly",
        commit_sha: "273b85fbebf7a9493af8c4102d40eb059c9fc6e7",
        commit_message: "Nightly build"
      )

      test_pid = self()

      with_mock HTTPoison,
        request: fn _method, url, body, _headers, _opts ->
          send(test_pid, {:sent, url, Poison.decode!(body)})
          {:ok, %HTTPoison.Response{status_code: 200}}
        end do
        assert PipelineFinished.handle_message(pipeline_finished_message())
      end

      assert_received {:sent, @slack_endpoint, slack}
      assert [%{"text" => text}] = slack["attachments"]
      assert text =~ ~r/^<\S+\|> passed — 273b85fbe Nightly build on nightly$/

      assert_received {:sent, @webhook_endpoint, webhook}

      assert webhook["revision"]["commit_sha"] == "273b85fbebf7a9493af8c4102d40eb059c9fc6e7"
      assert webhook["revision"]["commit_message"] == "Nightly build"
      assert webhook["revision"]["reference"] == "refs/heads/nightly"
      assert webhook["revision"]["branch"] == %{"name" => "nightly", "commit_range" => ""}
    end
  end

  ###
  ### Helper funcs
  ###

  defp pipeline_finished_message do
    InternalApi.Plumber.PipelineEvent.new(pipeline_id: @pipeline_id)
    |> InternalApi.Plumber.PipelineEvent.encode()
  end

  # Endpoints are checked by URL syntax only, so the test needs no DNS.
  defp allow_any_endpoint do
    previous = Application.get_env(:notifications, :block_internal_endpoints)
    Application.put_env(:notifications, :block_internal_endpoints, false)

    on_exit(fn ->
      if is_nil(previous),
        do: Application.delete_env(:notifications, :block_internal_endpoints),
        else: Application.put_env(:notifications, :block_internal_endpoints, previous)
    end)
  end

  defp mock_pipeline(fields) do
    alias InternalApi.Plumber

    pipeline =
      Plumber.Pipeline.new(
        Keyword.merge(
          [
            project_id: @project_id,
            hook_id: @hook_id,
            branch_name: "master",
            yaml_file_name: "semaphore.yml",
            result: :PASSED
          ],
          fields
        )
      )

    GrpcMock.stub(PipelinesMock, :describe, fn _, _ ->
      Plumber.DescribeResponse.new(
        response_status: Plumber.ResponseStatus.new(code: :OK),
        pipeline: pipeline
      )
    end)
  end

  defp mock_project_not_found, do: mock_project_status(:NOT_FOUND)

  defp mock_project_status(code) do
    alias InternalApi.Projecthub

    GrpcMock.stub(ProjectServiceMock, :describe, fn _, _ ->
      Projecthub.DescribeResponse.new(
        metadata:
          Projecthub.ResponseMeta.new(
            status:
              Projecthub.ResponseMeta.Status.new(code: Projecthub.ResponseMeta.Code.value(code))
          )
      )
    end)
  end

  defp mock_hook_not_found do
    alias InternalApi.{RepoProxy, ResponseStatus}

    GrpcMock.stub(RepoProxyMock, :describe, fn _, _ ->
      RepoProxy.DescribeResponse.new(
        status: ResponseStatus.new(code: ResponseStatus.Code.value(:BAD_PARAM))
      )
    end)
  end

  defp mock_pr_hook(pr_branch_name) do
    alias InternalApi.{RepoProxy, ResponseStatus}

    GrpcMock.stub(RepoProxyMock, :describe, fn _, _ ->
      RepoProxy.DescribeResponse.new(
        status: ResponseStatus.new(code: ResponseStatus.Code.value(:OK)),
        hook:
          RepoProxy.Hook.new(
            git_ref_type: :PR,
            branch_name: "main",
            pr_branch_name: pr_branch_name,
            pr_number: "12"
          )
      )
    end)
  end

  defp add_notification_with_slack_and_webhook do
    notification =
      Repo.insert!(%Notification{
        org_id: @org_id,
        creator_id: @creator_id,
        name: "Test Slack and Webhook Notification",
        spec: %{"rules" => []}
      })

    rule =
      Repo.insert!(%Rule{
        org_id: @org_id,
        notification_id: notification.id,
        name: "Test Slack and Webhook Rule",
        slack: %{"endpoint" => @slack_endpoint, "channels" => ["#test-channel"]},
        email: %{},
        webhook: %{"endpoint" => @webhook_endpoint, "action" => "post", "timeout" => 500}
      })

    for type <- ["project", "branch", "pipeline", "result"] do
      Repo.insert!(%Pattern{
        org_id: @org_id,
        rule_id: rule.id,
        type: type,
        regex: true,
        term: ".*"
      })
    end

    rule
  end

  defp authorize_everything do
    GrpcMock.stub(
      RBACMock,
      :list_user_permissions,
      fn _, _ ->
        InternalApi.RBAC.ListUserPermissionsResponse.new(
          permissions: ["organization.view", "project.view"]
        )
      end
    )
  end

  defp mock_grpc_services do
    alias InternalApi.{Plumber, Projecthub, RepoProxy, PlumberWF, Organization, ResponseStatus}

    GrpcMock.stub(
      PipelinesMock,
      :describe,
      fn _, _ ->
        Plumber.DescribeResponse.new(
          response_status: Plumber.ResponseStatus.new(code: :OK),
          pipeline:
            Plumber.Pipeline.new(
              project_id: @project_id,
              hook_id: @hook_id,
              branch_name: "master",
              yaml_file_name: "semaphore.yml",
              result: :PASSED
            )
        )
      end
    )

    GrpcMock.stub(
      ProjectServiceMock,
      :describe,
      fn _, _ ->
        project =
          Projecthub.Project.new(
            metadata:
              Projecthub.Project.Metadata.new(
                id: @project_id,
                org_id: @org_id,
                name: "test-project"
              )
          )

        Projecthub.DescribeResponse.new(
          metadata:
            Projecthub.ResponseMeta.new(
              status:
                Projecthub.ResponseMeta.Status.new(code: Projecthub.ResponseMeta.Code.value(:OK))
            ),
          project: project
        )
      end
    )

    GrpcMock.stub(
      RepoProxyMock,
      :describe,
      fn _, _ ->
        RepoProxy.DescribeResponse.new(
          status: ResponseStatus.new(code: ResponseStatus.Code.value(:OK)),
          hook: RepoProxy.Hook.new()
        )
      end
    )

    GrpcMock.stub(
      WorkflowMock,
      :describe,
      fn _, _ ->
        PlumberWF.DescribeResponse.new(
          status: ResponseStatus.new(code: ResponseStatus.Code.value(:OK)),
          workflow: PlumberWF.WorkflowDetails.new()
        )
      end
    )

    GrpcMock.stub(
      OrganizationMock,
      :describe,
      fn _, _ ->
        Organization.DescribeResponse.new(
          status: ResponseStatus.new(code: ResponseStatus.Code.value(:OK)),
          organization: Organization.Organization.new()
        )
      end
    )

    GrpcMock.stub(
      RBACMock,
      :list_user_permissions,
      fn _, _ ->
        InternalApi.RBAC.ListUserPermissionsResponse.new(permissions: [])
      end
    )
  end

  defp setup_notification_with_empty_creator do
    notification =
      Repo.insert!(%Notification{
        org_id: @org_id,
        creator_id: nil,
        name: "Test Notification Empty Creator",
        spec: %{"rules" => []}
      })

    create_rule_with_patterns(notification)
  end

  defp add_notification_with_rule_and_patterns do
    notification =
      Repo.insert!(%Notification{
        org_id: @org_id,
        creator_id: @creator_id,
        name: "Test Notification",
        spec: %{"rules" => []}
      })

    create_rule_with_patterns(notification)
  end

  defp create_rule_with_patterns(notification) do
    rule =
      Repo.insert!(%Rule{
        org_id: @org_id,
        notification_id: notification.id,
        name: "Test Rule",
        slack: %{
          "endpoint" => "https://hooks.slack.com/services/TEST",
          "channels" => ["#test-channel"]
        },
        email: %{},
        webhook: %{}
      })

    # Add patterns to the rule that will match our pipeline
    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "project",
      regex: true,
      term: ".*"
    })

    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "branch",
      regex: true,
      term: ".*"
    })

    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "pipeline",
      regex: true,
      term: ".*"
    })

    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "result",
      regex: true,
      term: ".*"
    })

    rule
  end

  defp add_notification_with_tag_patterns do
    notification =
      Repo.insert!(%Notification{
        org_id: @org_id,
        creator_id: @creator_id,
        name: "Test Tag Notification",
        spec: %{"rules" => []}
      })

    create_rule_with_tag_patterns(notification)
  end

  defp add_notification_with_branch_and_tag_patterns do
    notification =
      Repo.insert!(%Notification{
        org_id: @org_id,
        creator_id: @creator_id,
        name: "Test Branch and Tag Notification",
        spec: %{"rules" => []}
      })

    create_rule_with_branch_and_tag_patterns(notification)
  end

  defp create_rule_with_tag_patterns(notification) do
    rule =
      Repo.insert!(%Rule{
        org_id: @org_id,
        notification_id: notification.id,
        name: "Test Tag Rule",
        slack: %{
          "endpoint" => "https://hooks.slack.com/services/TEST",
          "channels" => ["#test-channel"]
        },
        email: %{},
        webhook: %{}
      })

    # Add patterns that will match tags starting with "v"
    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "project",
      regex: true,
      term: ".*"
    })

    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "pipeline",
      regex: true,
      term: ".*"
    })

    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "result",
      regex: true,
      term: ".*"
    })

    # Tag pattern that matches "v*"
    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "tag",
      regex: true,
      term: "^v.*"
    })

    rule
  end

  defp create_rule_with_branch_and_tag_patterns(notification) do
    rule =
      Repo.insert!(%Rule{
        org_id: @org_id,
        notification_id: notification.id,
        name: "Test Branch and Tag Rule",
        slack: %{
          "endpoint" => "https://hooks.slack.com/services/TEST",
          "channels" => ["#test-channel"]
        },
        email: %{},
        webhook: %{}
      })

    # Add patterns for all types
    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "project",
      regex: true,
      term: ".*"
    })

    # Branch pattern that only matches "master"
    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "branch",
      regex: false,
      term: "master"
    })

    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "pipeline",
      regex: true,
      term: ".*"
    })

    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "result",
      regex: true,
      term: ".*"
    })

    # Tag pattern that matches all tags (works for both branch and tag events)
    Repo.insert!(%Pattern{
      org_id: @org_id,
      rule_id: rule.id,
      type: "tag",
      regex: true,
      term: ".*"
    })

    rule
  end

  defp mock_tag_hook(tag_name) do
    GrpcMock.stub(
      RepoProxyMock,
      :describe,
      fn _, _ ->
        alias InternalApi.{RepoProxy, ResponseStatus}

        RepoProxy.DescribeResponse.new(
          status: ResponseStatus.new(code: ResponseStatus.Code.value(:OK)),
          hook:
            RepoProxy.Hook.new(
              git_ref_type: :TAG,
              git_ref: tag_name,
              branch_name: "refs/tags/#{tag_name}",
              pr_branch_name: "",
              tag_name: tag_name
            )
        )
      end
    )
  end

  defp mock_branch_hook(branch_name) do
    GrpcMock.stub(
      RepoProxyMock,
      :describe,
      fn _, _ ->
        alias InternalApi.{RepoProxy, ResponseStatus}

        RepoProxy.DescribeResponse.new(
          status: ResponseStatus.new(code: ResponseStatus.Code.value(:OK)),
          hook:
            RepoProxy.Hook.new(
              git_ref_type: :BRANCH,
              git_ref: branch_name,
              branch_name: branch_name,
              pr_branch_name: "",
              tag_name: ""
            )
        )
      end
    )
  end
end
