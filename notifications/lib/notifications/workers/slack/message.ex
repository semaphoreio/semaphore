defmodule Notifications.Workers.Slack.Message do
  def construct(channel, %{
        pipeline: pipeline,
        project: project,
        hook: hook,
        organization: organization
      }) do
    color = color(pipeline.result)
    author = author(hook)

    base_domain = Application.fetch_env!(:notifications, :domain)

    workflow_url =
      "https://#{organization.org_username}.#{base_domain}/workflows/#{pipeline.wf_id}?pipeline_id=#{pipeline.ppl_id}"

    commit = commit(pipeline, hook)
    commit_msg = commit_message(pipeline, hook)
    result = pipeline.result |> Atom.to_string() |> String.downcase()
    project_name = project.metadata.name
    pipeline_name = pipeline.name
    branch_name = pipeline.branch_name

    %{
      "username" => "Semaphore",
      "icon_url" =>
        "https://raw.githubusercontent.com/semaphoreio/semaphore/main/notifications/lib/notifications/workers/slack/icon_2026_72px.png",
      "channel" => channel,
      "attachments" => [
        %{
          "color" => color,
          "fallback" =>
            "#{author}<#{workflow_url}|#{pipeline_name}> #{result}#{details(commit_msg)}",
          "text" =>
            "#{author}<#{workflow_url}|#{pipeline_name}> #{result}#{details(commit ++ commit_msg)} on #{branch_name}",
          "author_name" => project_name
        }
      ]
    }
  end

  # Without a hook there is no author or repository URL, only the pipeline's
  # commit, and that is empty too if the pipeline ended while initializing.
  defp author(nil), do: ""
  defp author(hook), do: "#{hook.repo_host_username}'s "

  defp commit(%{commit_sha: ""}, nil), do: []
  defp commit(pipeline, nil), do: [String.slice(pipeline.commit_sha, 0..8)]

  defp commit(_pipeline, hook) do
    [
      "<#{hook.repo_host_url}/commit/#{hook.head_commit_sha}|#{String.slice(hook.head_commit_sha, 0..8)}>"
    ]
  end

  defp commit_message(%{commit_message: ""}, nil), do: []
  defp commit_message(pipeline, nil), do: [String.slice(pipeline.commit_message, 0..50)]
  defp commit_message(_pipeline, hook), do: [String.slice(hook.commit_message, 0..50)]

  defp details([]), do: ""
  defp details(parts), do: " — #{Enum.join(parts, " ")}"

  defp color(:PASSED), do: "#19a974"
  defp color(_), do: "#f75819"
end
