defmodule FrontWeb.JsonAnswersTest do
  @moduledoc """
  Some answers are made straight from the messages of other services. The scripts of the pages
  read them, so they have the fields of the messages and nothing else.
  """

  use FrontWeb.ConnCase

  alias Google.Protobuf.Timestamp
  alias InternalApi.Groups.Group
  alias InternalApi.SelfHosted.Agent

  @group %{
    "id" => "1",
    "name" => "é",
    "description" => "",
    "member_ids" => ["2", "3"]
  }

  test "a message in a map or a list", %{conn: conn} do
    group = %Group{id: "1", name: "é", member_ids: ["2", "3"]}

    assert answer(conn, group) == @group
    assert answer(conn, [group, nil, 1.5, "a"]) == [@group, nil, 1.5, "a"]

    assert answer(conn, %{"groups" => %{first: [group]}, count: 1}) ==
             %{"groups" => %{"first" => [@group]}, "count" => 1}
  end

  test "a message in a message, enums and times", %{conn: conn} do
    agent = %Agent{name: "a", state: 1, pid: 7, connected_at: %Timestamp{seconds: 5}}

    assert %{
             "name" => "a",
             "state" => 1,
             "pid" => 7,
             "connected_at" => %{"nanos" => 0, "seconds" => 5} = connected_at,
             "disabled_at" => nil
           } = answer = answer(conn, agent)

    assert map_size(connected_at) == 2
    assert Enum.sort(Map.keys(answer)) == field_names(Agent)
  end

  test "the error of a failed call", %{conn: conn} do
    error = GRPC.RPCError.exception(3, "é is taken")

    assert answer(conn, %{error: error}) ==
             %{"error" => %{"__exception__" => true, "status" => 3, "message" => "é is taken"}}
  end

  test "values that aren't messages", %{conn: conn} do
    assert answer(conn, %{
             at: ~U[2026-01-02 03:04:05Z],
             day: ~D[2026-01-02],
             price: Decimal.new("1.50"),
             names: MapSet.new(["a"]),
             escaped: "</script> \u2028"
           }) == %{
             "at" => "2026-01-02T03:04:05Z",
             "day" => "2026-01-02",
             "price" => 1.5,
             "names" => ["a"],
             "escaped" => "</script> \u2028"
           }
  end

  test "a message in the data of a page", %{conn: conn} do
    Support.Stubs.init()
    Support.Stubs.build_shared_factories()
    [user, organization] = [Support.Stubs.User.default(), Support.Stubs.Organization.default()]
    Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

    html =
      conn
      |> put_req_header("x-semaphore-org-id", organization.id)
      |> put_req_header("x-semaphore-user-id", user.id)
      |> get("/x/projects/#{Support.Stubs.DB.first(:projects).name}/onboarding")
      |> html_response(200)

    [_page, json] = Regex.run(~r/NewProjectBootstrapConfig = (.*);\n/, html)

    assert %{"project" => %{"commit_status" => %{"pipeline_files" => files} = status}} =
             Poison.decode!(json)

    assert Map.keys(status) == ["pipeline_files"]
    assert [%{"level" => 0, "path" => ".semaphore/semaphore.yml"} | _others] = files
    assert Enum.all?(files, &(map_size(&1) == 2))
  end

  defp answer(conn, data), do: conn |> Phoenix.Controller.json(data) |> json_response(200)

  defp field_names(module) do
    for {_number, field} <- module.__message_props__().field_props do
      to_string(field.name_atom)
    end
    |> Enum.sort()
  end
end
