defmodule RepositoryHub.Server.PrintedMessagesTest do
  @moduledoc """
  Requests and errors are printed in the log, so their printed form is what a search in the log relies on.
  """
  use ExUnit.Case, async: true

  alias InternalApi.Projecthub.Project.Spec.Repository.Whitelist
  alias InternalApi.Repository.{RepositoryService, UpdateRequest}

  test "a request" do
    request = %UpdateRequest{repository_id: "1", whitelist: %Whitelist{branches: ["main"]}}

    assert inspect(request) ==
             ~s(%InternalApi.Repository.UpdateRequest{repository_id: "1", url: "", pipeline_file: "", ) <>
               ~s(integration_type: :GITHUB_OAUTH_TOKEN, commit_status: nil, ) <>
               ~s(whitelist: %InternalApi.Projecthub.Project.Spec.Repository.Whitelist{branches: ["main"], tags: [], ) <>
               ~s(__unknown_fields__: []}, default_branch: "", user_id: "", __unknown_fields__: []})
  end

  test "an error of a call" do
    assert inspect(%GRPC.RPCError{status: 5, message: "none"}) == ~s(%GRPC.RPCError{status: 5, message: "none"})
  end

  test "no message of the API is printed with more than its fields" do
    types =
      for {_name, {request, _}, {response, _}, _} <- RepositoryService.Service.__rpc_calls__(),
          type <- [request, response],
          reduce: MapSet.new(),
          do: (types -> with_nested(type, types))

    assert MapSet.size(types) > 50

    for type <- types do
      fields = Enum.map(type.__message_props__().field_props, fn {_, field} -> field.name_atom end)
      oneofs = Enum.map(type.__message_props__().oneof, fn {name, _} -> name end)
      printed = Regex.scan(~r/(\w+): /, inspect(struct(type)), capture: :all_but_first) |> List.flatten()

      assert printed -- Enum.map([:__unknown_fields__ | fields ++ oneofs], &to_string/1) == []
    end
  end

  defp with_nested(type, types) do
    if type in types do
      types
    else
      for {_, %{embedded?: true, type: nested}} <- type.__message_props__().field_props,
          reduce: MapSet.put(types, type),
          do: (types -> with_nested(nested, types))
    end
  end
end
