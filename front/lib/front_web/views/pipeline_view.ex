# credo:disable-for-this-file Credo.Check.Readability.MaxLineLength
# credo:disable-for-this-file Credo.Check.Refactor.CyclomaticComplexity
# credo:disable-for-this-file Credo.Check.Design.DuplicatedCode

defmodule FrontWeb.PipelineView do
  require Logger
  use FrontWeb, :view

  def tree_view(conn, workflow) do
    {:safe, __MODULE__.PipelineTree.render(conn, workflow)}
  end

  def interactive_tree_view(pipelines, other) do
    {:safe, __MODULE__.InteractivePipelineTree.render(pipelines, other)}
  end

  defmodule InteractivePipelineTree do
    @moduledoc """
    Displays an interactive tree view of pipelines in a workflow.
    Output is similar to PipelineTree view, with additional JS hooks.
    """

    alias FrontWeb.PipelineView.TreeLike

    def render(pipelines, other_params) do
      first = TreeLike.find_top_pipeline(pipelines)
      rest = Enum.filter(pipelines, fn p -> p.id != first end)

      draw_subtree(first, 0, rest, other_params)
    end

    defp draw_subtree(root_pipeline, depth, pipelines, other_params) do
      render_params =
        [pipeline: root_pipeline, tree_connector: TreeLike.tree_connector(depth)] ++ other_params

      root = render_pipeline(render_params)

      {direct_children, rest} =
        TreeLike.direct_children_of(
          root_pipeline.id,
          pipelines
        )

      children =
        direct_children
        |> Enum.map(fn p -> draw_subtree(p, depth + 1, rest, other_params) end)

      ([root] ++ children)
      |> Enum.join("\n")
    end

    defp render_pipeline(params) do
      {:safe, render} = FrontWeb.WorkflowView.render("status/_interactive_pipeline.html", params)

      render
    end
  end

  defmodule PipelineTree do
    @moduledoc """
    Displays a tree view of pipelines in a workflow. The input is the list of the
    pipelines execcuted in one workflow. The output is a tree view html.

    Example output:

    Passed Build & Test ⋮ 00:23
    Passed └ Deploy to Staging ⋮ 01:09
    Passed    └ Deploy to Production ⋮ 01:09
    Passed    └ Deploy to Production ⋮ 01:09
    """

    alias FrontWeb.PipelineView.TreeLike

    def render(conn, workflow) do
      pipelines = workflow.pipelines
      other_params = [conn: conn, workflow: workflow, selected_pipeline_id: nil]
      first = TreeLike.find_top_pipeline(pipelines)
      rest = Enum.filter(pipelines, fn p -> p.id != first end)

      draw_subtree(first, 0, rest, other_params)
    end

    defp draw_subtree(root_pipeline, depth, pipelines, other_params) do
      render_params =
        [pipeline: root_pipeline, tree_connector: TreeLike.tree_connector(depth)] ++ other_params

      root = render_pipeline(render_params)

      {direct_children, rest} =
        TreeLike.direct_children_of(
          root_pipeline.id,
          pipelines
        )

      children =
        direct_children
        |> Enum.map(fn p -> draw_subtree(p, depth + 1, rest, other_params) end)

      ([root] ++ children)
      |> Enum.join("\n")
    end

    defp render_pipeline(params) do
      FrontWeb.WorkflowView.render("status/_pipeline.html", params)
      |> then(fn {:safe, html} ->
        html
      end)
    end
  end

  defmodule TreeLike do
    def find_top_pipeline(pipelines) when length(pipelines) == 1 do
      Enum.at(pipelines, 0)
    end

    def find_top_pipeline(pipelines) do
      pipelines
      |> Enum.find(fn p ->
        p.promotion_of == "" and p.partial_rerun_of == ""
      end)
    end

    def direct_children_of(pipeline_id, pipelines) do
      children = Enum.filter(pipelines, fn p -> direct_child?(pipeline_id, p) end)
      rest = Enum.filter(pipelines, fn p -> !direct_child?(pipeline_id, p) end)

      {children, rest}
    end

    def tree_connector(depth) do
      case depth do
        0 ->
          ""

        1 ->
          "<span class='mid-gray mr1'>└</span>"

        _ ->
          pad_to_left = 24 * (depth - 1)
          "<span class='mid-gray mr1' style='padding-left: #{pad_to_left}px'>└</span>"
      end
    end

    defp direct_child?(parent_id, child) do
      child.promotion_of == parent_id || child.partial_rerun_of == parent_id
    end
  end

  def pipeline_favicon_status(pipeline),
    do: pipeline_favicon_status(pipeline.state, pipeline.result)

  defp pipeline_favicon_status(:RUNNING, _), do: "running"
  defp pipeline_favicon_status(:STOPPING, _), do: "stopping"
  defp pipeline_favicon_status(:DONE, :PASSED), do: "passed"
  defp pipeline_favicon_status(:DONE, :FAILED), do: "failed"
  defp pipeline_favicon_status(:DONE, :STOPPED), do: "stopped"
  defp pipeline_favicon_status(:DONE, :CANCELED), do: "canceled"
  defp pipeline_favicon_status(_, _), do: "pending"

  def pipeline_status(pipeline, path),
    do: pipeline_status(pipeline.state, pipeline.result, path)

  def pipeline_status(:INITIALIZING, _, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-orange'>Pending</a>"

  def pipeline_status(:PENDING, _, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-orange'>Pending</a>"

  def pipeline_status(:QUEUING, _, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-orange'>Queuing</a>"

  def pipeline_status(:RUNNING, _, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-indigo'>Running</a>"

  def pipeline_status(:STOPPING, _, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-indigo'>Stopping</a>"

  def pipeline_status(:DONE, :PASSED, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-green'>Passed</a>"

  def pipeline_status(:DONE, :FAILED, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-red'>Failed</a>"

  def pipeline_status(:DONE, :STOPPED, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-gray'>Stopped</a>"

  def pipeline_status(:DONE, :CANCELED, path),
    do:
      "<a href='#{path}' class='link db flex-shrink-0 f6 br2 w3 tc white mr2 ba bg-gray'>Canceled</a>"

  def pipeline_running_state(:RUNNING),
    do: "run"

  def pipeline_running_state(_),
    do: ""

  def pipeline_duration(pipeline),
    do: pipeline_duration(pipeline, pipeline.state, pipeline.result)

  def pipeline_duration(_pipeline, :INITIALIZING, _),
    do: "00:00"

  def pipeline_duration(_pipeline, :PENDING, _),
    do: "00:00"

  def pipeline_duration(_pipeline, :QUEUING, _),
    do: "00:00"

  def pipeline_duration(pipeline, :RUNNING, _),
    do: pipeline_duration_time(pipeline)

  def pipeline_duration(pipeline, :STOPPING, _),
    do: pipeline_duration_time(pipeline)

  def pipeline_duration(pipeline, :DONE, :PASSED),
    do: pipeline_duration_time(pipeline)

  def pipeline_duration(pipeline, :DONE, :FAILED),
    do: pipeline_duration_time(pipeline)

  def pipeline_duration(pipeline, :DONE, :STOPPED),
    do: pipeline_duration_time(pipeline)

  def pipeline_duration(pipeline, :DONE, :CANCELED),
    do: pipeline_duration_time(pipeline)

  def pipeline_duration_seconds(pipeline) do
    FrontWeb.SharedView.total_seconds(
      pipeline.timeline.running_at,
      pipeline.timeline.done_at
    )
  end

  def pipeline_duration_time(pipeline) do
    pipeline
    |> pipeline_duration_seconds
    |> Front.DurationFormatter.format()
  end

  def pipeline_status_large(pipeline),
    do: pipeline_status_large(pipeline.state, pipeline.result)

  def pipeline_status_large(:INITIALIZING, _),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-orange'>Pending</div>"

  def pipeline_status_large(:PENDING, _),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-orange'>Pending</div>"

  def pipeline_status_large(:QUEUING, _),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-orange'>Queuing</div>"

  def pipeline_status_large(:RUNNING, _),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-indigo'>Running</div>"

  def pipeline_status_large(:STOPPING, _),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-indigo'>Stopping</div>"

  def pipeline_status_large(:DONE, :PASSED),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-green'>Passed</div>"

  def pipeline_status_large(:DONE, :FAILED),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-red'>Failed</div>"

  def pipeline_status_large(:DONE, :STOPPED),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-gray'>Stopped</div>"

  def pipeline_status_large(:DONE, :CANCELED),
    do: "<div class='flex-shrink-0 f6 br2 lh-copy w3 tc white mr2 ba bg-gray'>Canceled</div>"

  def pipeline_timer_color(pipeline), do: pipeline_timer_color(pipeline.state, pipeline.result)

  def pipeline_timer_color(:INITIALIZING, _), do: "orange"

  def pipeline_timer_color(:PENDING, _), do: "orange"

  def pipeline_timer_color(:QUEUING, _), do: "orange"

  def pipeline_timer_color(:RUNNING, _), do: "indigo"

  def pipeline_timer_color(:STOPPING, _), do: "indigo"

  def pipeline_timer_color(:DONE, :PASSED), do: "green"

  def pipeline_timer_color(:DONE, :FAILED), do: "red"

  def pipeline_timer_color(:DONE, :STOPPED), do: "gray"

  def pipeline_timer_color(:DONE, :CANCELED), do: "gray"

  def pipeline_stoppable?(pipeline) do
    pipeline.state != :DONE && pipeline.state != :STOPPING
  end

  def pipeline_rebuildable?(pipeline) do
    pipeline.state == :DONE && pipeline.result != :PASSED
  end

  def anonymous?(conn) do
    conn.assigns.anonymous
  end

  def format_triggerer(conn, workflow, pipeline) do
    # If we don't have a triggerer, we format the action in an old way.
    # We should remove this check eventually
    Map.get(pipeline, :triggerer, :none)
    |> case do
      :none ->
        Logger.warn("Pipeline #{pipeline.id} has no triggerer")
        action_string(conn, workflow, pipeline)

      triggerer ->
        [
          format_trigger_type(conn, triggerer),
          format_triggered_by(conn, triggerer, workflow),
          format_owner(conn, triggerer),
          format_terminator(conn, triggerer)
        ]
        |> Enum.filter(&(&1 != ""))
        |> Enum.join(" ")
    end
  end

  defp format_triggered_by(conn, triggerer, workflow) do
    case triggered_by_link(conn, triggerer, workflow) do
      %{label: label, url: url} -> link(label, to: url) |> raw_safe_string()
      nil -> ""
    end
  end

  def triggered_by_link(conn, triggerer, workflow) do
    case triggerer.triggered_by do
      {:workflow, workflow_id} ->
        %{label: "Workflow", url: workflow_path(conn, :show, workflow_id)}

      {:pipeline, pipeline_id} ->
        %{
          label: "Pipeline",
          url: workflow_path(conn, :show, workflow.id, pipeline_id: pipeline_id)
        }

      {:task, {task_id, _}} ->
        %{label: "Task", url: schedulers_path(conn, :show, workflow.project_name, task_id)}

      _ ->
        nil
    end
  end

  defp format_terminator(_conn, triggerer) do
    if triggerer.is_terminated? do
      case triggerer.terminated_by do
        {:user, _} = user ->
          "- Stopped by #{format_user(user)}"

        {:name, _} = user ->
          "- Stopped by #{format_user(user)}"

        _ ->
          "- Stopped"
      end
    else
      ""
    end
  end

  defp format_owner(_conn, triggerer) do
    triggerer.owner
    |> case do
      {:user, _} = user ->
        "by #{format_user(user)}"

      {:name, _} = user ->
        "by #{format_user(user)}"

      _ ->
        ""
    end
  end

  defp format_user(user), do: escape_unsafe_string(trigger_user_name(user) || "N/A")

  def trigger_user_name({:user, {_user_id, ""}}), do: "[Deleted User]"
  def trigger_user_name({:user, {_user_id, user_name}}), do: user_name
  def trigger_user_name({:name, name}), do: name
  def trigger_user_name(_), do: nil

  @spec format_trigger_type(any(), Front.Models.Pipeline.Triggerer.t()) :: String.t()
  def format_trigger_type(_conn, triggerer) do
    case triggerer.trigger_type do
      :INITIAL_WORKFLOW ->
        "Triggered by push"

      :WORKFLOW_RERUN ->
        "Triggered by rerun of a"

      :API ->
        "Triggered by API call"

      :SCHEDULED_RUN ->
        "Scheduled run of a"

      :SCHEDULED_MANUAL_RUN ->
        "Manual run of a"

      :PIPELINE_PARTIAL_RERUN ->
        "Partial rerun of a"

      :MANUAL_PROMOTION ->
        "Manual promotion"

      :AUTO_PROMOTION ->
        "Auto promoted"
    end
  end

  def action_string(conn, workflow, pipeline) do
    cond do
      pipeline.terminated_by != "" ->
        action_string(:terminated, conn, workflow, pipeline)

      pipeline.partial_rerun_of != "" ->
        action_string(:partial_rerun_of, conn, workflow, pipeline)

      Map.has_key?(pipeline, :origin) ->
        action_string(:promotion, conn, workflow, pipeline)

      workflow.rerun_of != "" ->
        action_string(:rerun_of, conn, workflow, pipeline)

      true ->
        action_string(:trigger, conn, workflow, pipeline)
    end
  end

  def action_string(:terminated, _conn, _workflow, pipeline) do
    cond do
      pipeline.terminator ->
        "Stopped by #{escape_unsafe_string(pipeline.terminator.name)}"

      pipeline.terminated_by == "branch deletion" ->
        "Stopped by branch deletion"

      pipeline.terminated_by == "admin" ->
        "Stopped by Semaphore"

      true ->
        "Stopped"
    end
  end

  def action_string(:promotion, _conn, _workflow, pipeline) do
    if Map.has_key?(pipeline, :promoted_by) do
      "Promoted by #{pipeline.promoted_by.name}"
      |> escape_unsafe_string()
    else
      "Auto-Promoted"
    end
  end

  def action_string(:partial_rerun_of, conn, workflow, pipeline) do
    link =
      link("Pipeline",
        to: workflow_path(conn, :show, workflow.id, pipeline_id: pipeline.partial_rerun_of)
      )
      |> raw_safe_string()

    "Triggered by partial rerun of a #{link}"
  end

  def action_string(:rerun_of, conn, workflow, _pipeline) do
    link =
      link("Workflow", to: workflow_path(conn, :show, workflow.rerun_of))
      |> raw_safe_string()

    "Triggered by rerun of a #{link} #{by_requester_info(workflow)}"
  end

  def action_string(:trigger, _conn, workflow, _pipeline) do
    case workflow.triggered_by do
      :HOOK ->
        "Triggered by push by #{escape_unsafe_string(workflow.hook.repo_host_username)}"

      :SCHEDULE ->
        "Triggered by scheduler"

      :API ->
        "Triggered call to API #{by_requester_info(workflow)}"

      :MANUAL_RUN ->
        "Triggered manually #{by_requester_info(workflow)}"
    end
  end

  defp by_requester_info(workflow) do
    Map.get(workflow, :requester)
    |> case do
      %{name: name} = _requester ->
        "by #{name}"
        |> escape_unsafe_string()

      nil ->
        ""
    end
  end

  def pipeline_status_color(pipeline), do: pipeline_status_color(pipeline.state, pipeline.result)
  def pipeline_status_color(:INITIALIZING, _), do: "orange"
  def pipeline_status_color(:PENDING, _), do: "orange"
  def pipeline_status_color(:QUEUING, _), do: "orange"
  def pipeline_status_color(:RUNNING, _), do: "indigo"
  def pipeline_status_color(:STOPPING, _), do: ""
  def pipeline_status_color(:DONE, :PASSED), do: "green"
  def pipeline_status_color(:DONE, :FAILED), do: "red"
  def pipeline_status_color(:DONE, :STOPPED), do: ""
  def pipeline_status_color(:DONE, :CANCELED), do: ""

  def pipeline_status_text(pipeline), do: pipeline_status_text(pipeline.state, pipeline.result)
  def pipeline_status_text(:INITIALIZING, _), do: "Enqueued"
  def pipeline_status_text(:PENDING, _), do: "Enqueued"
  def pipeline_status_text(:QUEUING, _), do: "Enqueued"
  def pipeline_status_text(:RUNNING, _), do: "Running..."
  def pipeline_status_text(:STOPPING, _), do: "Stopping..."
  def pipeline_status_text(:DONE, :PASSED), do: "Passed"
  def pipeline_status_text(:DONE, :FAILED), do: "Failed"
  def pipeline_status_text(:DONE, :STOPPED), do: "Stopped"
  def pipeline_status_text(:DONE, :CANCELED), do: "Canceled"

  def pipeline_status_badge(pipeline), do: pipeline_status_badge(pipeline.state, pipeline.result)

  def pipeline_status_badge(:INITIALIZING, _),
    do: "<span class='bg-gray white br1 pv1 ph2'>Pending</span>"

  def pipeline_status_badge(:QUEUING, _),
    do: "<span class='bg-gray white br1 pv1 ph2'>Enqueued</span>"

  def pipeline_status_badge(:PENDING, _),
    do: "<span class='bg-gray white br1 pv1 ph2'>Pending</span>"

  def pipeline_status_badge(:RUNNING, _), do: "<span class='badge badge-running'>Running…</span>"

  def pipeline_status_badge(:STOPPING, _),
    do: "<span class='bg-gray white br1 pv1 ph2'>Stopping</span>"

  def pipeline_status_badge(:DONE, :PASSED), do: "<span class='badge badge-passed'>Passed</span>"
  def pipeline_status_badge(:DONE, :FAILED), do: "<span class='badge badge-failed'>Failed</span>"

  def pipeline_status_badge(:DONE, :STOPPED),
    do: "<span class='bg-gray white br1 pv1 ph2'>Stopped</span>"

  # this should never happen
  def pipeline_status_badge(_, _), do: ""

  def pipeline_status_icon_name(:INITIALIZING, _), do: "icn-not-started"
  def pipeline_status_icon_name(:PENDING, _), do: "icn-not-started"
  def pipeline_status_icon_name(:QUEUING, _), do: "icn-enqueued"
  def pipeline_status_icon_name(:RUNNING, _), do: "icn-running"
  def pipeline_status_icon_name(:STOPPING, _), do: "icn-not-started"
  def pipeline_status_icon_name(:DONE, :PASSED), do: "icn-passed"
  def pipeline_status_icon_name(:DONE, :FAILED), do: "icn-failed"
  def pipeline_status_icon_name(:DONE, :STOPPED), do: "icn-stopped"
  def pipeline_status_icon_name(:DONE, :CANCELED), do: "icn-skipped"

  def render("map.json", assigns = %{pipeline: pipeline}) do
    %{
      id: pipeline.id,
      state: pipeline.state,
      result: pipeline.result,
      error_html:
        if(Front.WorkflowPage.Errors.has_errors?(pipeline),
          do:
            Phoenix.View.render_to_string(__MODULE__, "pipeline/_error.html", pipeline: pipeline)
        ),
      init_job: map_init_job(pipeline.compile_task),
      done: pipeline_poll_state(pipeline) == "done",
      blocks: Enum.map(pipeline.blocks, &map_block/1),
      after_jobs: Enum.map(pipeline.after_task.jobs, &map_after_job/1),
      promotions: map_promotions(assigns)
    }
  end

  defp map_init_job(%{present?: true, job_log_path: url} = task) when is_binary(url),
    do: %{
      url: url,
      status: map_init_job_status(task),
      started_at: Map.get(task, :started_at),
      finished_at: Map.get(task, :done_at)
    }

  defp map_init_job(_), do: nil

  defp map_init_job_status(%{running?: true}), do: :running
  defp map_init_job_status(%{failed?: true}), do: :failed
  defp map_init_job_status(%{done?: true}), do: :passed
  defp map_init_job_status(_), do: :pending

  defp map_promotions(%{switch: :unchanged}), do: nil

  defp map_promotions(%{
         switch: switch,
         conn: conn,
         pipeline: pipeline,
         can_promote?: can_promote?
       })
       when not is_nil(switch) do
    Enum.map(switch.targets, fn target ->
      %{
        name: target.name,
        trigger_url:
          target_path(conn, :trigger, pipeline.workflow_id, pipeline.id, switch.id, target.name),
        can_promote: can_promote? and (is_nil(target.deployment) or target.deployment.allowed?),
        deployment: map_deployment(target.deployment),
        parameters:
          Enum.map(target.parameters, fn param ->
            %{
              name: param.name,
              description: param.description,
              required: param.required,
              options: param.options,
              default_value: param.default_value
            }
          end),
        events:
          Enum.map(target.events, fn event ->
            %{
              pipeline_id: if(event.pipeline_id in [nil, ""], do: nil, else: event.pipeline_id),
              processed: event.processed,
              result: event.result,
              auto: event.auto_triggered,
              triggered_at: event.triggered_at,
              author: event.author && event.author.name,
              author_avatar:
                if(event.author && event.author.github_uid not in [nil, ""],
                  do: event.author.avatar_url
                )
            }
          end)
      }
    end)
  end

  defp map_promotions(_), do: []

  defp map_deployment(nil), do: nil

  defp map_deployment(deployment) do
    %{
      name: deployment.name,
      allowed: deployment.allowed?,
      message:
        deployment.message &&
          String.replace(
            deployment.message,
            "%{deployment_target}",
            "#{deployment.name} Deployment Target"
          )
    }
  end

  defp map_block(block) do
    %{
      name: block.name,
      dependencies: block.dependencies,
      jobs: Enum.map(block.jobs, &map_job(&1, block))
    }
  end

  defp map_job(job = %{state: state}, block) do
    %{
      id: job_link_id(job),
      name: job.name,
      status: map_job_status(state, job.result),
      started_at: timestamp_seconds(job.started_at),
      finished_at: timestamp_seconds(job.finished_at),
      reused: reused_job?(job) or reused_block?(block)
    }
  end

  defp map_job(job, block) do
    %{
      id: nil,
      name: job.name,
      status: never_run_job_status(block),
      started_at: nil,
      finished_at: nil,
      reused: false
    }
  end

  defp never_run_job_status(%{skipped?: true}), do: :skipped
  defp never_run_job_status(%{result: result}) when result in [:CANCELED, :STOPPED], do: :canceled
  defp never_run_job_status(_), do: :pending

  defp map_job_status(:ENQUEUED, _), do: :queued
  defp map_job_status(:RUNNING, _), do: :running
  defp map_job_status(:FINISHED, :PASSED), do: :passed
  defp map_job_status(:FINISHED, :FAILED), do: :failed
  defp map_job_status(:FINISHED, :STOPPED), do: :stopped
  defp map_job_status(_, _), do: :pending

  defp map_after_job(job) do
    %{
      id: job.id,
      name: job.name,
      status: map_after_job_status(job),
      started_at: job.started_at,
      finished_at: job.done_at,
      reused: false
    }
  end

  defp map_after_job_status(%{running?: true}), do: :running
  defp map_after_job_status(%{failed?: true}), do: :failed
  defp map_after_job_status(%{stopped?: true}), do: :stopped
  defp map_after_job_status(%{passed?: true}), do: :passed
  defp map_after_job_status(_), do: :pending

  defp timestamp_seconds(%{seconds: seconds}), do: seconds
  defp timestamp_seconds(_), do: nil

  def reused_job?(job), do: Map.get(job, :original_job_id, "") not in [nil, ""]

  def reused_block?(block), do: Map.get(block, :reused_from, "") not in [nil, ""]

  def job_link_id(job) do
    case Map.get(job, :original_job_id, "") do
      original when original not in [nil, ""] -> original
      _ -> job.id
    end
  end

  def job_status_color(job), do: job_status_color(job.state, job.result)
  def job_status_color(:ENQUEUED, _), do: "light-gray"
  def job_status_color(:RUNNING, _), do: "indigo"
  def job_status_color(:STOPPING, _), do: "gray"
  def job_status_color(:FINISHED, :PASSED), do: "green"
  def job_status_color(:FINISHED, :STOPPED), do: "gray"
  def job_status_color(:FINISHED, :FAILED), do: "red"

  def nodes(blocks, conn) do
    blocks
    |> Enum.map(fn block ->
      %{
        name: block.name,
        skipped: block.skipped?,
        html:
          render(FrontWeb.PipelineView, "_block.html", block: block, conn: conn)
          |> elem(1)
          |> Enum.join("")
      }
    end)
  end

  def edges(blocks) do
    blocks
    |> Enum.map(fn dependent_block ->
      dependent_block.dependencies
      |> Enum.map(fn dependency_name ->
        %{source: dependency_name, target: dependent_block.name, color: "#98a9a9"}
      end)
    end)
    |> List.flatten()
  end

  def indirect_edges(blocks) do
    blocks
    |> Enum.map(fn dependent_block ->
      dependent_block.indirect_dependencies
      |> Enum.map(fn dependency_name ->
        %{source: dependency_name, target: dependent_block.name, color: "#98a9a9"}
      end)
    end)
    |> List.flatten()
  end

  def deployment_message(conn, deployment) do
    link_to_deployment =
      Phoenix.HTML.Link.link(deployment.name,
        to: deployments_path(conn, :index, conn.assigns.project.name)
      )

    replacement = safe_to_string(link_to_deployment) <> " Deployment Target"

    deployment.message
    |> escape_unsafe_string()
    |> String.replace("%{deployment_target}", replacement)
  end

  def pipeline_poll_state(pipeline) do
    if pipeline.state == :DONE do
      pipeline
      |> Map.get(:after_task, %{})
      |> Map.get(:jobs, [])
      |> case do
        nil -> []
        other -> other
      end
      |> Enum.reduce(true, fn job, all_done? ->
        all_done? && job.done?
      end)
      |> case do
        true -> "done"
        _ -> "poll"
      end
    else
      "poll"
    end
  end

  def pipeline_poll_initialized_state(pipeline) do
    if pipeline.state != :INITIALIZING do
      pipeline
      |> Map.get(:after_task, %{})
      |> Map.get(:jobs, [])
      |> case do
        nil -> []
        other -> other
      end
      |> Enum.reduce(true, fn job, all_done? ->
        all_done? && job.done?
      end)
      |> case do
        true -> "done"
        _ -> "poll"
      end
    else
      "poll"
    end
  end

  def timer_action(pipeline) do
    if pipeline.state == :RUNNING do
      "run"
    end
  end

  def job_total_time(job) do
    cond do
      job.state == :RUNNING ->
        :os.system_time(:seconds) - job.started_at.seconds

      job.state == :FINISHED && job.started_at ->
        job.finished_at.seconds - job.started_at.seconds

      true ->
        0
    end
  end

  def job_timer_placeholder?(job) do
    finished? = Map.get(job, :state) == :FINISHED || Map.get(job, :done?, false)

    finished? && is_nil(Map.get(job, :started_at))
  end

  def job_timer_label(job) do
    if job_timer_placeholder?(job) do
      "--:--"
    else
      job
      |> job_total_time()
      |> Front.DurationFormatter.format()
    end
  end

  def job_data(job, conn) do
    if conn.assigns.organization_id in [] || Application.get_env(:front, :environment) == :dev do
      [action: "triggerJobModal", id: job.id]
    else
      []
    end
  end

  @doc """
  Marks a job box for the job resources side bar (the icon is added on the client).
  Empty unless the feature is enabled and the viewer has project.view.
  """
  def job_resources_data(job, conn) do
    if Front.JobMetrics.visible?(conn) do
      [job_resources_id: job_link_id(job)]
    else
      []
    end
  end

  def child_pipeline_id(pipeline) do
    if pipeline && pipeline.switch && pipeline.switch.pipeline do
      pipeline.switch.pipeline.id
    else
      nil
    end
  end

  def with_after_task(pipeline) do
    pipeline
    |> Map.get(:after_task, %{})
    |> Map.get(:present?, false)
  end

  def with_switch(nil), do: false
  def with_switch(%{switch: nil}), do: false
  def with_switch(_), do: true

  def run_pipeline?(pipeline) do
    if pipeline.state == :RUNNING, do: "run"
  end

  def total_seconds(pipeline) do
    FrontWeb.SharedView.total_seconds(pipeline.timeline.running_at, pipeline.timeline.done_at)
  end

  def total_time(pipeline) do
    FrontWeb.SharedView.total_time(pipeline.timeline.running_at, pipeline.timeline.done_at)
  end

  def color_class(pipeline) do
    pipeline_timer_color(pipeline)
  end
end
