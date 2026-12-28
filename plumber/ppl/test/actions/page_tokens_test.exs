defmodule Ppl.Actions.PageTokensTest do
  @moduledoc """
  A page token that one version of the service gave has to work in the next one, and the other way
  around: during a deploy both answer the requests of one caller.
  """
  use Ppl.IntegrationCase

  alias InternalApi.Plumber.{ListRequestersRequest, PipelineService}
  alias InternalApi.PlumberWF.{ListGroupedKSRequest, WorkflowService}
  alias Paginator.Cursor
  alias Plumber.Proto

  # Made on Erlang 24
  @lists "g3QAAAACZAACaWRhDGQAC2luc2VydGVkX2F0dAAAAAlkAApfX3N0cnVjdF9fZAAURWxpeGlyLk5haXZlRGF0ZVR" <>
           "pbWVkAAhjYWxlbmRhcmQAE0VsaXhpci5DYWxlbmRhci5JU09kAANkYXlhDmQABGhvdXJhFmQAC21pY3Jvc2Vj" <>
           "b25kaAJiAAHiQGEGZAAGbWludXRlYQ1kAAVtb250aGELZAAGc2Vjb25kYRRkAAR5ZWFyYgAAB-c="
  @latest "g3QAAAACZAACaWRtAAAABDVmMmFkAAp1cGRhdGVkX2F0dAAAAA1kAApfX3N0cnVjdF9fZAAPRWxpeGlyLkRhdGVU" <>
            "aW1lZAAIY2FsZW5kYXJkABNFbGl4aXIuQ2FsZW5kYXIuSVNPZAADZGF5YQ5kAARob3VyYRZkAAttaWNyb3NlY2" <>
            "9uZGgCYgAB4kBhBmQABm1pbnV0ZWENZAAFbW9udGhhC2QABnNlY29uZGEUZAAKc3RkX29mZnNldGEAZAAJdGlt" <>
            "ZV96b25lbQAAAAdFdGMvVVRDZAAKdXRjX29mZnNldGEAZAAEeWVhcmIAAAfnZAAJem9uZV9hYmJybQAAAANVVEM="
  @grouped "g3QAAAACZAACaWRhDGQAC2luc2VydGVkX2F0RkHZVPxAB-a0"

  setup do
    {:ok, channel} = Plumber.Grpc.Connection.connect("localhost:50053")
    {:ok, channel: channel}
  end

  test "of lists of pipelines and workflows" do
    for {token, values} <- [
          {@lists, %{id: 12, inserted_at: ~N[2023-11-14 22:13:20.123456]}},
          {@latest, %{id: "5f2a", updated_at: ~U[2023-11-14 22:13:20.123456Z]}},
          {@grouped, %{id: 12, inserted_at: 1_700_000_000.123456}}
        ] do
      assert Cursor.decode(token) == values
      assert values |> Cursor.encode() |> Cursor.decode() == values
    end
  end

  test "of the grouped list, in a request", %{channel: channel} do
    for direction <- [:NEXT, :PREVIOUS] do
      request =
        Proto.deep_new!(ListGroupedKSRequest,
          project_id: UUID.uuid4(),
          page_size: 5,
          page_token: @grouped,
          direction: direction
        )

      assert {:ok, response} = WorkflowService.Stub.list_grouped_ks(channel, request)
      assert response.workflows == []
    end
  end

  test "of the list of requesters, in a request", %{channel: channel} do
    token =
      ~s({"organization_id":"#{UUID.uuid4()}","page":2,"page_size":10,) <>
        ~s("requested_at_gt":"2023-11-14T22:13:20.123456Z",) <>
        ~s("requested_at_lte":"2023-11-15T22:13:20.123456Z"})

    request = Proto.new(ListRequestersRequest, page_token: Base.encode64(token))
    assert {:ok, response} = PipelineService.Stub.list_requesters(channel, request)
    assert %{requesters: [], next_page_token: ""} = response

    request = Proto.new(ListRequestersRequest, page_token: "?")
    assert {:error, error} = PipelineService.Stub.list_requesters(channel, request)
    assert error.message =~ "Can't decode page token"
  end
end
