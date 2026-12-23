defmodule PublicAPI.ApiSpec.KeyOrder do
  @moduledoc """
  Keeps the order of paths and schemas in the rendered specification. The order of a map with more
  than 32 keys changes between Erlang versions. New names come last, in alphabetical order.
  """

  @paths String.split(
           """
           /dashboards
           /secrets
           /projects/{project_id_or_name}/secrets/{id_or_name}
           /workflows/{wf_id}
           /dashboards/{id_or_name}
           /pipelines/{pipeline_id}/terminate
           /secrets/{id_or_name}
           /projects/{project_id_or_name}/tasks/{task_id}/triggers
           /pipelines/{pipeline_id}/describe_topology
           /projects/{project_id_or_name}/tasks/{task_id}
           /pipelines/{pipeline_id}/partial_rebuild
           /projects
           /agents/{agent_name}
           /self_hosted_agent_types
           /pipelines
           /projects/{project_id_or_name}/secrets
           /self_hosted_agent_types/{agent_type_name}
           /notifications
           /workflows
           /projects/{project_id_or_name}/deployment_targets/{id_or_name}/deactivate
           /projects/{project_id_or_name}/deployment_targets
           /projects/{project_id_or_name}/tasks
           /agents
           /projects/{project_id_or_name}/deployment_targets/{id_or_name}/history
           /workflows/{wf_id}/terminate
           /projects/{project_id_or_name}/deployment_targets/{id_or_name}
           /projects/{project_id_or_name}/deployment_targets/{id_or_name}/activate
           /yaml
           /pipelines/{pipeline_id}
           /self_hosted_agent_types/{agent_type_name}/disable_all
           /workflows/{wf_id}/reschedule
           /notifications/{id_or_name}
           /projects/{project_id_or_name}
           """,
           "\n",
           trim: true
         )

  @schemas String.split(
             """
             Nullable SimpleProject
             Contributor
             SelfHostedAgents.ListAgentsResponse
             Notifications.DeleteResponse
             Secrets.Secret
             Pipelines.DescribeTopologyResp
             Resource Id
             DeploymentTargets.DeploymentTarget
             Projects.Project
             Projects.DeleteResponse
             DeploymentTargets.UpdateRequest
             Notifications.Notification.Rule.Status
             Pipelines.Pipeline
             Notifications.Notification.Status
             DeploymentTargets.Name
             Project.ID
             Secrets.Checkout
             SelfHostedAgents.OperationResponse
             Secrets.ListResponse
             Task.Spec
             Notifications.ListResponse
             Branch.ID
             Kind
             Workflows.Workflow
             Hook.ID
             Workflow.ID
             Task.ReplaceRequestBody
             Timestamp
             DeploymentTargets.ListResponse
             Secrets.Secret.EnvVar
             Organization.ID
             Workflows.ScheduleResponse
             Job.ID
             Task.CreateRequestBody
             Task.Parameter
             DeploymentTargets.DeleteResponse
             Error.Validation
             Pipelines.Block
             Secrets.Secret.File
             Workflows.TerminateResponse
             Nullable Name
             DeploymentTargets.CreateRequest
             Dashboards.ListResponse
             SelfHostedAgents.DisableAllRequest
             Name
             Workflows.RescheduleResponse
             Deployment.ID
             Secrets.AccessConfig
             Task.Trigger.Spec
             ProjectSecrets.Secret
             Task.Trigger.Parameter
             Pipelines.ListResp
             DisplayName
             Secrets.DeleteResponse
             TerminateResponse
             SimpleOrganization
             Workflows.ScheduleParameters
             DeploymentTargets.DeploymentTarget.ObjectRule.Branch
             Task.ID
             User
             DeploymentTargets.DeploymentTarget.ObjectRule.Branch.MatchType
             Task.Metadata
             Task.Trigger
             DeploymentTargets.DeploymentTarget.ObjectRule.Branch.All
             Pipelines.DescribeResp
             Notifications.Notification
             Notifications.Notification.Rule
             Pipeline.ID
             Task.Trigger.Metadata
             Requester
             SelfHostedAgents.AgentType
             Secret.Name
             Projects.RunType
             DeploymentTargets.HistoryResponse
             Tasks.ListResponse
             PageSize
             PartialRebuildResponse
             DeploymentTarget.ID
             Requester.ID
             ApiVersion
             Notification.ID
             DeploymentTargets.CordonResponse
             SelfHostedAgents.AgentTypeListResponse
             DeploymentTargets.DeploymentTarget.ObjectRule.Tag.MatchType
             DeploymentTargets.DeploymentTarget.ObjectRule.Tag
             Workflows.ListResponse
             User.ID
             Project.Name
             Dashboard
             SelfHostedAgents.Agent
             Error
             SelfHostedAgents.AgentType.NameSettings
             Secret.ID
             DeploymentTargets.HistoryItem
             DeploymentTargets.DeploymentTarget.ObjectRule.Tag.All
             Projects.ListResponse
             Pipelines.Result
             Tasks.Task
             ProjectSecrets.ListResponse
             """,
             "\n",
             trim: true
           )

  def apply(spec) do
    spec
    |> Map.update!("paths", &sort(&1, @paths))
    |> update_in(["components", "schemas"], &sort(&1, @schemas))
  end

  defp sort(map, names) do
    known = for name <- names, Map.has_key?(map, name), do: {name, map[name]}
    new = map |> Map.drop(names) |> Enum.sort_by(&elem(&1, 0))

    Jason.OrderedObject.new(known ++ new)
  end
end
