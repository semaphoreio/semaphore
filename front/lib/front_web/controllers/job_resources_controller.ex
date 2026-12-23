defmodule FrontWeb.JobResourcesController do
  @moduledoc """
  Job page "Resources" tab and the workflow page side bar data.

  Both actions answer 404 unless `Front.JobMetrics.enabled?/1` holds for the
  organization, so with the feature off nothing reaches the metrics service.
  """
  use FrontWeb, :controller

  alias Front.{Async, JobMetrics}
  alias Front.Models.{Job, Organization, Pipeline, RepoProxy, Workflow}
  alias FrontWeb.Plugs

  # The service reports `running` until it finalizes, which can lag the job's end for a long time.
  # Once the job itself has been finished for longer than this, the job's own state wins.
  @finished_grace_seconds 60

  plug(:require_feature)
  plug(Plugs.PutProjectAssigns)
  plug(Plugs.FetchPermissions, scope: "project")
  plug(Plugs.PageAccess, permissions: "project.view")
  plug(Plugs.Header when action in [:show])

  def show(conn, _params) do
    job = conn.assigns.job
    project = conn.assigns.project
    org_id = conn.assigns.organization_id

    fetch_org = Async.run(fn -> Organization.find(org_id) end)
    fetch_ppl = Async.run(fn -> Pipeline.find(job.ppl_id, detailed: true) end)
    {:ok, ppl} = Async.await(fetch_ppl)
    fetch_wf = Async.run(fn -> Workflow.find(ppl.workflow_id) end)
    {:ok, workflow} = Async.await(fetch_wf)
    fetch_hook = Async.run(fn -> RepoProxy.find(workflow.hook_id) end)
    {:ok, org} = Async.await(fetch_org)
    {:ok, hook} = Async.await(fetch_hook)

    assigns =
      %{
        js: :job_resources,
        layout: {FrontWeb.LayoutView, "job.html"},
        user: conn.assigns.layout_model.user,
        hook: hook,
        organization: org,
        workflow: workflow,
        workflow_name: hook.commit_message |> String.split("\n") |> hd,
        pipeline: ppl,
        block: find_block(ppl, job.id),
        job: job,
        project: project,
        badge_pollman: %{state: job.state, href: "/jobs/#{job.id}/status_badge"},
        title: "Resources・#{job.name}・#{project.name}",
        resources: resources(conn, job)
      }
      |> Front.Breadcrumbs.Job.construct(conn, "Resources")

    render(conn, "show.html", assigns)
  end

  @doc """
  JSON for the Resources tab and the side bar while a job runs.

  Without `since`: the same payload the page starts from. With `since` (a cursor from
  the previous response): only the newer entries, for the client to append.
  Answers 503 when the metrics service is unavailable, so the client backs off.
  """
  def data(conn, %{"since" => since}) when is_binary(since) and since != "" do
    job = conn.assigns.job

    if JobMetrics.valid_cursor?(since) do
      case fetch(conn, job, since: since) do
        {:ok, fetched} ->
          json(conn, %{
            mode: "delta",
            running: service_running?(fetched, job),
            cursor: fetched.cursor || since,
            more: fetched.more,
            entries: fetched.entries
          })

        {:error, :not_found} ->
          json(conn, %{mode: "none", running: job.state in ["pending", "running"]})

        {:error, _} ->
          conn |> put_status(503) |> json(%{mode: "unavailable"})
      end
    else
      conn |> put_status(400) |> json(%{mode: "invalid"})
    end
  end

  def data(conn, _params) do
    case resources(conn, conn.assigns.job) do
      %{mode: "unavailable"} = body -> conn |> put_status(503) |> json(body)
      body -> json(conn, body)
    end
  end

  @doc "Side bar data for one job, requested only when its icon is clicked."
  def summary(conn, _params) do
    job = conn.assigns.job
    base = %{job_id: job.id, job_name: job.name, detail_url: "/jobs/#{job.id}/resources"}

    case fetch(conn, job) do
      {:ok, fetched} ->
        if service_running?(fetched, job) do
          json(conn, Map.merge(base, live(fetched, job)))
        else
          json(
            conn,
            Map.merge(base, %{
              mode: "ok",
              running: false,
              summary: fetched |> JobMetrics.analyze(job) |> JobMetrics.summary()
            })
          )
        end

      {:error, :not_found} ->
        json(conn, Map.merge(base, %{mode: "none", running: job.state in ["pending", "running"]}))

      {:error, _} ->
        json(conn, Map.merge(base, %{mode: "unavailable"}))
    end
  end

  defp resources(conn, job) do
    case fetch(conn, job) do
      {:ok, fetched} ->
        if service_running?(fetched, job) do
          live(fetched, job)
        else
          %{mode: "analysis", running: false, analysis: JobMetrics.analyze(fetched, job)}
        end

      {:error, :not_found} ->
        %{mode: "none", running: job.state in ["pending", "running"]}

      {:error, _} ->
        %{mode: "unavailable", running: false}
    end
  end

  defp service_running?(fetched, job),
    do: fetched.state == "running" and not finished_past_grace?(job)

  defp finished_past_grace?(%{state: state} = job)
       when state in ["passed", "failed", "stopped"] do
    case job.timeline do
      %{finished_at: finished_at} when is_integer(finished_at) ->
        System.os_time(:second) - finished_at > @finished_grace_seconds

      _ ->
        true
    end
  end

  defp finished_past_grace?(_job), do: false

  # A running job: the stripped entries so far and the cursor; the client renders and appends.
  defp live(fetched, job) do
    timeline = job.timeline || %{}

    %{
      mode: "live",
      running: true,
      cursor: fetched.cursor,
      more: fetched.more,
      entries: fetched.entries,
      job: %{
        machine_type: job.machine_type,
        started_ms: if(is_integer(timeline[:started_at]), do: timeline[:started_at] * 1000)
      }
    }
  end

  # Self-hosted jobs report no metrics: skip the call.
  # A reused job never ran: its metrics are recorded under the job that did. The copy carries
  # that job's timeline and machine type, so only the id changes.
  defp fetch(conn, job, opts \\ [])
  defp fetch(_conn, %{self_hosted: true}, _opts), do: {:error, :not_found}

  defp fetch(conn, job, opts),
    do: JobMetrics.fetch(conn.assigns.organization_id, Job.source_job_id(job), opts)

  defp require_feature(conn, _opts) do
    if JobMetrics.enabled?(conn.assigns[:organization_id]) do
      conn
    else
      conn
      |> FrontWeb.PageController.status404(%{})
      |> halt()
    end
  end

  defp find_block(ppl, job_id) do
    Enum.find(ppl.blocks, fn block -> Enum.any?(block.jobs, &(&1.id == job_id)) end)
  end
end
