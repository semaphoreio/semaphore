defmodule Front.ProjectPage.CacheInvalidatorTest do
  use ExUnit.Case

  alias Support.Stubs.DB

  alias Front.ProjectPage.CacheInvalidator
  alias Front.ProjectPage.Model

  setup do
    Cacheman.clear(:front)

    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    project = DB.first(:projects)
    pipeline = DB.first(:pipelines)
    organization = DB.first(:organizations)

    [
      project: project,
      pipeline: pipeline,
      organization: organization
    ]
  end

  describe "pipeline_event" do
    test "invalidates project page caches for one git ref and all together", %{
      project: project,
      pipeline: pipeline
    } do
      branch_cache_key =
        "project_page_model/#{Model.cache_version()}/project_id=#{project.id}/ref_types=branch/list_mode=latest/"

      all_git_refs_cache_key =
        "project_page_model/#{Model.cache_version()}/project_id=#{project.id}/ref_types=/list_mode=latest/"

      Cacheman.put(
        :front,
        branch_cache_key,
        "test content"
      )

      Cacheman.put(
        :front,
        all_git_refs_cache_key,
        "test content"
      )

      assert Cacheman.exists?(:front, branch_cache_key)
      assert Cacheman.exists?(:front, all_git_refs_cache_key)

      InternalApi.Plumber.PipelineEvent.new(
        pipeline_id: pipeline.id,
        timestamp: %Google.Protobuf.Timestamp{seconds: 1, nanos: 1}
      )
      |> InternalApi.Plumber.PipelineEvent.encode()
      |> CacheInvalidator.pipeline_event()

      refute Cacheman.exists?(:front, branch_cache_key)
      refute Cacheman.exists?(:front, all_git_refs_cache_key)
    end
  end

  describe "pipeline_event with hook ref types and missing data" do
    setup %{project: project} do
      on_exit(fn -> Application.delete_env(:front, :preheat_project_page) end)

      keys =
        for ref_type <- ["branch", "pr", "tag", ""], into: %{} do
          {ref_type,
           "project_page_model/#{Model.cache_version()}/project_id=#{project.id}/ref_types=#{ref_type}/list_mode=latest/"}
        end

      Enum.each(keys, fn {_, key} -> Cacheman.put(:front, key, "test content") end)

      [keys: keys, workflow: DB.first(:workflows), branch: DB.first(:branches)]
    end

    for {ref_type, type_key} <- [{"branch", :BRANCH}, {"pr", :PR}, {"tag", :TAG}],
        preheat <- [nil, "true"] do
      @ref_type ref_type
      @type_key type_key
      @preheat preheat

      test "#{ref_type} hook, preheat=#{inspect(preheat)}: refreshes own ref type and all", ctx do
        set_preheat(@preheat)
        hook_id = insert_hook(ctx.branch, @type_key)

        ctx.workflow
        |> Support.Stubs.Pipeline.create(project_id: ctx.project.id, hook_id: hook_id)
        |> send_pipeline_event()

        assert_touched(ctx.keys[@ref_type], @preheat)
        assert_touched(ctx.keys[""], @preheat)

        (Map.keys(ctx.keys) -- [@ref_type, ""])
        |> Enum.each(fn other -> assert_untouched(ctx.keys[other]) end)
      end
    end

    for preheat <- [nil, "true"] do
      @preheat preheat

      test "empty hook id, preheat=#{inspect(preheat)}: refreshes only all ref types", ctx do
        set_preheat(@preheat)

        ctx.workflow
        |> Support.Stubs.Pipeline.create(project_id: ctx.project.id, hook_id: "")
        |> send_pipeline_event()

        assert_touched(ctx.keys[""], @preheat)
        Enum.each(["branch", "pr", "tag"], &assert_untouched(ctx.keys[&1]))
      end

      test "hook not found, preheat=#{inspect(preheat)}: refreshes only all ref types", ctx do
        set_preheat(@preheat)

        FunRegistry.set!(Support.FakeServices.RepoProxyService, :describe, fn _, _ ->
          InternalApi.RepoProxy.DescribeResponse.new(
            status:
              InternalApi.ResponseStatus.new(
                code: InternalApi.ResponseStatus.Code.value(:BAD_PARAM),
                message: "Hook not found"
              )
          )
        end)

        ctx.workflow
        |> Support.Stubs.Pipeline.create(
          project_id: ctx.project.id,
          hook_id: Support.Stubs.UUID.gen()
        )
        |> send_pipeline_event()

        assert_touched(ctx.keys[""], @preheat)
        Enum.each(["branch", "pr", "tag"], &assert_untouched(ctx.keys[&1]))
      end

      test "project not found, preheat=#{inspect(preheat)}: skips without crashing", ctx do
        set_preheat(@preheat)

        ctx.workflow
        |> Support.Stubs.Pipeline.create(project_id: Support.Stubs.UUID.gen())
        |> send_pipeline_event()

        Enum.each(ctx.keys, fn {_, key} -> assert_untouched(key) end)
      end

      test "summary event with empty hook id, preheat=#{inspect(preheat)}: refreshes only all ref types",
           ctx do
        set_preheat(@preheat)

        pipeline =
          Support.Stubs.Pipeline.create(ctx.workflow, project_id: ctx.project.id, hook_id: "")

        InternalApi.Velocity.PipelineSummaryAvailableEvent.new(
          pipeline_id: pipeline.id,
          timestamp: %Google.Protobuf.Timestamp{seconds: 1, nanos: 1}
        )
        |> InternalApi.Velocity.PipelineSummaryAvailableEvent.encode()
        |> CacheInvalidator.pipeline_summary_event()

        assert_touched(ctx.keys[""], @preheat)
        Enum.each(["branch", "pr", "tag"], &assert_untouched(ctx.keys[&1]))
      end
    end

    test "projecthub error other than not found still raises so the event is retried", ctx do
      GrpcMock.stub(ProjecthubMock, :describe, fn _, _ ->
        InternalApi.Projecthub.DescribeResponse.new(
          metadata:
            InternalApi.Projecthub.ResponseMeta.new(
              status:
                InternalApi.Projecthub.ResponseMeta.Status.new(
                  code: InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION)
                )
            )
        )
      end)

      pipeline =
        Support.Stubs.Pipeline.create(ctx.workflow, project_id: ctx.project.id, hook_id: "")

      assert_raise CaseClauseError, fn -> send_pipeline_event(pipeline) end
      Enum.each(ctx.keys, fn {_, key} -> assert_untouched(key) end)
    end

    test "repo_proxy transport error still raises so the event is retried", ctx do
      FunRegistry.set!(Support.FakeServices.RepoProxyService, :describe, fn _, _ ->
        raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "unavailable"
      end)

      pipeline =
        Support.Stubs.Pipeline.create(ctx.workflow,
          project_id: ctx.project.id,
          hook_id: Support.Stubs.UUID.gen()
        )

      assert_raise MatchError, fn -> send_pipeline_event(pipeline) end
      Enum.each(ctx.keys, fn {_, key} -> assert_untouched(key) end)
    end
  end

  defp set_preheat(nil), do: Application.delete_env(:front, :preheat_project_page)
  defp set_preheat(value), do: Application.put_env(:front, :preheat_project_page, value)

  defp insert_hook(branch, type_key) do
    hook =
      branch
      |> Support.Stubs.Hook.build()
      |> Map.put(:git_ref_type, InternalApi.RepoProxy.Hook.Type.value(type_key))

    DB.insert(:hooks, %{
      id: hook.hook_id,
      project_id: branch.project_id,
      branch_id: branch.id,
      api_model: hook
    })

    hook.hook_id
  end

  defp send_pipeline_event(pipeline) do
    InternalApi.Plumber.PipelineEvent.new(
      pipeline_id: pipeline.id,
      timestamp: %Google.Protobuf.Timestamp{seconds: 1, nanos: 1}
    )
    |> InternalApi.Plumber.PipelineEvent.encode()
    |> CacheInvalidator.pipeline_event()
  end

  # invalidate deletes the key, refresh replaces the content with fresh data
  defp assert_touched(key, nil), do: refute(Cacheman.exists?(:front, key))

  defp assert_touched(key, "true") do
    {:ok, value} = Cacheman.get(:front, key)

    refute value in [nil, "test content"]
  end

  defp assert_untouched(key), do: assert(Cacheman.get(:front, key) == {:ok, "test content"})

  describe "project_updated" do
    test "invalidates project page caches", %{organization: organization, project: project} do
      tag_cache_key =
        "project_page_model/#{Model.cache_version()}/project_id=#{project.id}/ref_types=tag/list_mode=latest/"

      branch_cache_key =
        "project_page_model/#{Model.cache_version()}/project_id=#{project.id}/ref_types=branch/list_mode=latest/"

      pr_cache_key =
        "project_page_model/#{Model.cache_version()}/project_id=#{project.id}/ref_types=pr/list_mode=latest/"

      all_git_refs_cache_key =
        "project_page_model/#{Model.cache_version()}/project_id=#{project.id}/ref_types=/list_mode=latest/"

      Cacheman.put(
        :front,
        tag_cache_key,
        "test content"
      )

      Cacheman.put(
        :front,
        branch_cache_key,
        "test content"
      )

      Cacheman.put(
        :front,
        pr_cache_key,
        "test content"
      )

      Cacheman.put(
        :front,
        all_git_refs_cache_key,
        "test content"
      )

      InternalApi.Projecthub.ProjectUpdated.new(
        project_id: project.id,
        org_id: organization.id,
        timestamp: %Google.Protobuf.Timestamp{seconds: 1, nanos: 1}
      )
      |> InternalApi.Projecthub.ProjectUpdated.encode()
      |> CacheInvalidator.project_updated()

      refute Cacheman.exists?(:front, tag_cache_key)
      refute Cacheman.exists?(:front, branch_cache_key)
      refute Cacheman.exists?(:front, pr_cache_key)
      refute Cacheman.exists?(:front, all_git_refs_cache_key)
    end
  end
end
