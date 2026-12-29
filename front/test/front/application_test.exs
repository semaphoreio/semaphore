defmodule Front.ApplicationTest do
  use ExUnit.Case, async: false

  @yaml_provider {FeatureProvider.YamlProvider,
                  [yaml_path: "test/support/features.yml", agent_name: :feature_provider_agent]}

  describe "children/1" do
    setup do
      path = System.get_env("FEATURE_YAML_PATH")
      System.put_env("FEATURE_YAML_PATH", "test/support/features.yml")

      on_exit(fn ->
        if path,
          do: System.put_env("FEATURE_YAML_PATH", path),
          else: System.delete_env("FEATURE_YAML_PATH")
      end)
    end

    test "everything a request needs starts before the endpoint, so it stops after it" do
      ids = @yaml_provider |> Front.Application.children() |> Enum.map(&child_id/1)
      {before_endpoint, _} = Enum.split_while(ids, &(&1 != FrontWeb.Endpoint))

      needed_by_requests =
        [Front.Tracing.Store, :feature_provider_agent, child_id(task_supervisor())] ++
          Enum.map(Front.Application.cache(), &child_id/1)

      assert FrontWeb.Endpoint in ids
      assert needed_by_requests -- before_endpoint == []
    end
  end

  defp task_supervisor, do: {Task.Supervisor, [name: Front.TaskSupervisor]}

  defp child_id(child), do: Supervisor.child_spec(child, []).id
end
