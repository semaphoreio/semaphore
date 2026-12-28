defmodule Support.Neighbours do
  @moduledoc """
  One call of each kind that zebra makes to another service.
  """

  alias Support.RawService
  alias Zebra.Apis.DeploymentTargets
  alias Zebra.Apis.PublicJobApi.Auth
  alias Zebra.FeatureHubProvider
  alias Zebra.Workers.Agent.{HostedAgent, SelfHostedAgent}
  alias Zebra.Workers.JobRequestFactory, as: Factory
  alias Zebra.Workers.Scheduler

  @endpoints [
    :artifacthub_api_endpoint,
    :cachehub_api_endpoint,
    :chmura_endpoint,
    :dt_api_endpoint,
    :feature_api_endpoint,
    :loghub2_api_endpoint,
    :organization_api_endpoint,
    :projecthub_api_endpoint,
    :rbac_endpoint,
    :repo_proxy_api_endpoint,
    :repository_api_endpoint,
    :secrethub_api_endpoint,
    :self_hosted_agents_grpc_endpoint
  ]

  @calls [
    :machines,
    :org_machines,
    :features,
    :org_features,
    :organization,
    :quotas,
    :project,
    :project_by_name,
    :repository,
    :hook,
    :cache,
    :secrets,
    :secret_settings,
    :identity_token,
    :artifact_token,
    :log_token,
    :target,
    :projects,
    :permissions,
    :occupy,
    :release,
    :agent_types,
    :occupy_self_hosted,
    :release_self_hosted,
    :stop_self_hosted
  ]

  @doc "The names of all calls."
  def calls, do: @calls

  @doc "Sends all calls of one test to this address."
  def use_address(address), do: Enum.each(@endpoints, &RawService.use_address(&1, address))

  def call(:machines), do: FeatureHubProvider.provide_machines(nil)
  def call(:org_machines), do: FeatureHubProvider.provide_machines("org")
  def call(:features), do: FeatureHubProvider.provide_features(nil)
  def call(:org_features), do: FeatureHubProvider.provide_features("org")
  def call(:organization), do: Factory.Organization.find("org")
  def call(:quotas), do: Scheduler.Org.fetch_org("org")
  def call(:project), do: Factory.Project.find_by_id("project", "org", "user")
  def call(:project_by_name), do: Factory.Project.find_by_name("my project", "org", "user")
  def call(:repository), do: Factory.Repository.find("repository")
  def call(:hook), do: Factory.RepoProxy.find_("repo_proxy-hook")
  def call(:cache), do: Factory.Cache.find("cache", nil, "org", :pipeline_job)

  def call(:artifact_token),
    do: Factory.Artifacthub.generate_token("store", "job", "project", spec())

  def call(:log_token), do: Factory.Loghub2.generate_token("job")
  def call(:target), do: DeploymentTargets.verify_dt_access("target", "user", :PR, "7")
  def call(:projects), do: Auth.list_accessible_projects("org", "user")
  def call(:permissions), do: Auth.can_start_pipeline?("org", "user", "project")
  def call(:occupy), do: HostedAgent.occupy(job("e1-standard-2"))
  def call(:release), do: HostedAgent.release(job("e1-standard-2"))
  def call(:agent_types), do: SelfHostedAgent.list("org")
  def call(:occupy_self_hosted), do: SelfHostedAgent.occupy(job("s1-local"))
  def call(:release_self_hosted), do: SelfHostedAgent.release(job("s1-local"))
  def call(:stop_self_hosted), do: SelfHostedAgent.stop(job("s1-local"))

  def call(:secrets) do
    project = %{id: "project"}
    Factory.Secrets.load("org", "job", spec(), project, hook(), :pipeline_job, "target")
  end

  def call(:secret_settings) do
    Factory.Secrets.validate_job_secrets("org", spec(), :debug, "target")
  end

  def call(:identity_token) do
    Factory.OpenIDConnect.load(
      job("e1-standard-2"),
      env_vars(%{"SEMAPHORE_GIT_REPO_NAME" => "app", "SEMAPHORE_GIT_REF" => "refs/heads/main"}),
      %{org_username: "acme"},
      %{id: "project", name: "my project"},
      :pipeline_job,
      env_vars(%{"SEMAPHORE_WORKFLOW_TRIGGERED_BY_API" => "true"})
    )
  end

  defp job(machine_type) do
    %Zebra.Models.Job{
      id: "job",
      organization_id: "org",
      project_id: "project",
      agent_id: "agent",
      machine_type: machine_type,
      machine_os_image: "ubuntu2204",
      spec: %{"env_vars" => []}
    }
  end

  defp env_vars(values) do
    for {name, value} <- values, do: %{"name" => name, "value" => Base.encode64(value)}
  end

  defp spec do
    Zebra.Models.Job.decode_spec(%{
      "project_id" => "project",
      "agent" => %{"machine" => %{"type" => "e1-standard-2", "os_image" => ""}},
      "secrets" => [%{"name" => "aws"}],
      "env_vars" => [%{"name" => "SEMAPHORE_WORKFLOW_ID", "value" => "workflow"}]
    })
  end

  defp hook do
    struct!(InternalApi.RepoProxy.Hook,
      hook_id: "hook",
      user_id: "user",
      git_ref_type: 0,
      pr_slug: ""
    )
  end
end
