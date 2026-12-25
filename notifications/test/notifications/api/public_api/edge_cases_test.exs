defmodule Notifications.Api.PublicApi.EdgeCasesTest do
  use Notifications.DataCase
  import ExUnit.CaptureLog

  alias Notifications.Models.Notification, as: Model
  alias Semaphore.Notifications.V1alpha.NotificationsApi.Stub
  alias Semaphore.Notifications.V1alpha.ListNotificationsRequest

  @org_id Ecto.UUID.generate()
  @user_id Ecto.UUID.generate()
  @headers %{"x-semaphore-user-id" => @user_id, "x-semaphore-org-id" => @org_id}

  @internal_error {:error, %GRPC.RPCError{status: 2, message: "Internal Server Error"}}

  setup do
    GrpcMock.stub(RBACMock, :list_user_permissions, fn _, _ ->
      %InternalApi.RBAC.ListUserPermissionsResponse{
        permissions: ["organization.notifications.manage", "organization.notifications.view"]
      }
    end)

    {:ok, channel} = GRPC.Stub.connect("localhost:50051")
    {:ok, channel: channel}
  end

  test "the name is stored as it is sent, and can't be blank or too long", %{channel: channel} do
    for name <- ["  two  words\t", "Žluťoučký 日本", "abcdefghijklmnop"] do
      assert {:ok, %{metadata: %{name: ^name}}} = create(channel, name)
      assert {:ok, %{name: ^name}} = Model.find_by_name(@org_id, name)
    end

    for name <- ["", "  ", String.duplicate("x", 300), Ecto.UUID.generate()],
        do: assert(create(channel, name) == @internal_error)
  end

  test "a request without the headers of a user is an error", %{channel: channel} do
    for headers <- [%{}, Map.delete(@headers, "x-semaphore-user-id")] do
      assert create(channel, "n", headers) == @internal_error
      assert list(channel, [], headers) == @internal_error
    end
  end

  test "the texts of the errors", %{channel: channel} do
    assert {:ok, _} = create(channel, "taken")

    assert create(channel, "taken") ==
             {:error, %GRPC.RPCError{status: 9, message: "name 'taken' has already been taken"}}

    # Names have letters of all languages, and the text of an error shows the name
    for name <- ["Žluťoučký 日本 🚀", "a\tb", "50% off"] do
      assert {:ok, _} = create(channel, name)
      message = "name '#{name}' has already been taken"
      assert create(channel, name) == {:error, %GRPC.RPCError{status: 9, message: message}}
    end

    assert create(channel, "n", %{@headers | "x-semaphore-user-id" => "nobody"}) ==
             {:error,
              %GRPC.RPCError{status: 3, message: "Invalid user_id: expected a valid UUID"}}

    assert list(channel, page_size: 301) ==
             {:error, %GRPC.RPCError{status: 3, message: "Page size can't exceed 300"}}
  end

  test "an error is logged once, and a refused request isn't", %{channel: channel} do
    count = fn request ->
      log = capture_log(fn -> assert {:error, _} = request.() end)
      length(String.split(log, "[error]")) - 1
    end

    assert count.(fn -> create(channel, "") end) == 1
    assert count.(fn -> list(channel, page_size: 301) end) == 0
  end

  test "a rule with states is refused", %{channel: channel} do
    notification = Support.Factories.Notification.api_model("n")
    [rule | _] = notification.spec.rules

    for states <- [[:STARTED], [7]] do
      rule = %{rule | filter: %{rule.filter | states: states}}
      notification = %{notification | spec: %{notification.spec | rules: [rule]}}

      assert Stub.create_notification(channel, notification, metadata: @headers) ==
               @internal_error
    end

    assert Model.find_by_name(@org_id, "n") == {:error, :not_found}
  end

  test "a page token from an older release still works", %{channel: channel} do
    for name <- ["a", "b ž日", "c"], do: {:ok, _} = create(channel, name)
    {:ok, %{id: id}} = Model.find_by_name(@org_id, "b ž日")

    # An Erlang map with the names `id` and `name`, as Erlang 25 and older write them
    text = fn text -> <<109, byte_size(text)::32, text::binary>> end
    names = [<<100, 0, 2, "id">>, text.(id), <<100, 0, 4, "name">>, text.("b ž日")]
    token = Base.url_encode64(IO.iodata_to_binary([<<131, 116, 0, 0, 0, 2>> | names]))

    assert {:ok, page} = list(channel, page_size: 2, page_token: token)
    assert Enum.map(page.notifications, & &1.metadata.name) == ["c"]

    assert {:ok, %{next_page_token: token}} = list(channel, page_size: 2)

    assert token |> Base.url_decode64!() |> :erlang.binary_to_term() == %{
             id: id,
             name: "b ž日"
           }
  end

  defp create(channel, name, headers \\ @headers) do
    notification = Support.Factories.Notification.api_model(name)
    Stub.create_notification(channel, notification, metadata: headers)
  end

  defp list(channel, request, headers \\ @headers) do
    request = struct!(ListNotificationsRequest, request)
    Stub.list_notifications(channel, request, metadata: headers)
  end
end
