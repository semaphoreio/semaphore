defmodule PublicAPI.Handlers.SpecTest do
  use ExUnit.Case, async: true

  @url "http://localhost:4004/api-spec/openapi.json"

  setup_all do
    {:ok, response} = HTTPoison.get(@url)
    assert response.status_code == 200
    {:ok, body: response.body, spec: Jason.decode!(response.body, objects: :ordered_objects)}
  end

  test "paths and schemas keep their order", ctx do
    assert ["/dashboards", "/secrets", "/projects/{project_id_or_name}/secrets/{id_or_name}" | _] =
             keys(ctx.spec["paths"])

    schemas = keys(ctx.spec["components"]["schemas"])

    assert ["Nullable SimpleProject", "Contributor", "SelfHostedAgents.ListAgentsResponse" | _] =
             schemas

    assert length(schemas) == map_size(PublicAPI.ApiSpec.spec().components.schemas)
    assert length(keys(ctx.spec["paths"])) == map_size(PublicAPI.ApiSpec.spec().paths)
  end

  test "everything else is what the library renders", ctx do
    rendered = PublicAPI.ApiSpec.spec() |> Jason.encode!() |> without_example_ids()
    assert without_example_ids(ctx.body) == rendered
  end

  test "the kind that is listed is the one of agents", ctx do
    kind = ctx.spec["components"]["schemas"]["Kind"]
    assert {kind["default"], kind["example"]} == {"SelfHostedAgent", "SelfHostedAgent"}
  end

  test "names that are not in the list come last, in alphabetical order" do
    paths = %{"/yaml" => %{}, "/zoo" => %{}, "/dashboards" => %{}, "/ant" => %{}}
    spec = %{"paths" => paths, "components" => %{"schemas" => %{}}}

    ordered = PublicAPI.ApiSpec.KeyOrder.apply(spec)
    assert keys(ordered["paths"]) == ["/dashboards", "/yaml", "/ant", "/zoo"]
  end

  # the ids in the examples are random
  defp without_example_ids(body) do
    body
    |> String.replace(~r/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/, "id")
    |> Jason.decode!()
  end

  defp keys(object), do: Enum.map(object.values, &elem(&1, 0))
end
