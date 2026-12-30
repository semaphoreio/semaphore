defmodule Notifications.Workers.Slack.MessageTest do
  use Notifications.DataCase

  alias Notifications.Workers.Slack.Message

  describe ".construct" do
    test "constructs a message" do
      channel = "#dev-null"

      project = Support.Factories.Project.build()
      workflow = Support.Factories.Workflow.build(project)

      data = %{
        project: project,
        pipeline: Support.Factories.Pipeline.build(project, workflow),
        blocks: [Support.Factories.Block.build()],
        hook: Support.Factories.Hook.build(),
        organization: Support.Factories.Organization.build(),
        workflow: workflow
      }

      expected_message = %{
        "attachments" => [
          %{
            "author_name" => "test-repo",
            "color" => "#f75819",
            "fallback" =>
              "test-username's <https://ribizzla.testing.com/workflows/?pipeline_id=#{data[:pipeline].ppl_id}|Build & Test> failed — Update README.md",
            "text" =>
              "test-username's <https://ribizzla.testing.com/workflows/?pipeline_id=#{data[:pipeline].ppl_id}|Build & Test> failed — <https://github.com/test/test-repo/commit/273b85fbebf7a9493af8c4102d40eb059c9fc6e7|273b85fbe> Update README.md on master"
          }
        ],
        "channel" => "#dev-null",
        "icon_url" =>
          "https://raw.githubusercontent.com/semaphoreio/semaphore/main/notifications/lib/notifications/workers/slack/icon_2026_72px.png",
        "username" => "Semaphore"
      }

      assert Message.construct(channel, data) == expected_message
    end

    test "constructs a message from the pipeline when the hook is missing" do
      {attachment, workflow_link} = construct_without_hook(commit_message: "Nightly build")

      assert attachment["author_name"] == "test-repo"
      assert attachment["fallback"] == "#{workflow_link} failed — Nightly build"
      assert attachment["text"] == "#{workflow_link} failed — 273b85fbe Nightly build on master"
    end

    test "leaves out the commit when the hook and the commit data are missing" do
      {attachment, workflow_link} = construct_without_hook(commit_sha: "", commit_message: "")

      assert attachment["fallback"] == "#{workflow_link} failed"
      assert attachment["text"] == "#{workflow_link} failed on master"
    end

    test "leaves no gap when the hook and only one commit field are missing" do
      {attachment, workflow_link} = construct_without_hook(commit_message: "")

      assert attachment["fallback"] == "#{workflow_link} failed"
      assert attachment["text"] == "#{workflow_link} failed — 273b85fbe on master"

      {attachment, workflow_link} =
        construct_without_hook(commit_sha: "", commit_message: "Nightly build")

      assert attachment["fallback"] == "#{workflow_link} failed — Nightly build"
      assert attachment["text"] == "#{workflow_link} failed — Nightly build on master"
    end
  end

  defp construct_without_hook(pipeline_fields) do
    project = Support.Factories.Project.build()
    workflow = Support.Factories.Workflow.build(project)
    pipeline = struct!(Support.Factories.Pipeline.build(project, workflow), pipeline_fields)

    data = %{
      project: project,
      pipeline: pipeline,
      blocks: [Support.Factories.Block.build()],
      hook: nil,
      organization: Support.Factories.Organization.build(),
      workflow: workflow
    }

    assert %{"attachments" => [attachment], "channel" => "#dev-null"} =
             Message.construct("#dev-null", data)

    workflow_link =
      "<https://ribizzla.testing.com/workflows/?pipeline_id=#{pipeline.ppl_id}|Build & Test>"

    {attachment, workflow_link}
  end
end
