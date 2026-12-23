defmodule Audit.StoredTextTest do
  @moduledoc "An event is stored as it was sent, and with as few queries as possible."
  use Support.DataCase

  alias InternalApi.Audit.Event

  setup do
    stub_user()
    stub_feature()
    {:ok, org_id: Ecto.UUID.generate()}
  end

  test "text keeps its spaces, and only empty text becomes null", %{org_id: org_id} do
    texts = [
      {"  padded  ", "  padded  "},
      {"   ", "   "},
      {"\n", "\n"},
      {"\ttab\r\nline", "\ttab\r\nline"},
      {"\u00a0", "\u00a0"},
      {"Ünï ☃ 👩‍👩‍👧", "Ünï ☃ 👩‍👩‍👧"},
      {"", nil}
    ]

    for {text, _} <- texts do
      consume(org_id, %{
        username: "name#{text}",
        resource_id: text,
        resource_name: text,
        operation_id: text,
        ip_address: text,
        description: text
      })
    end

    {:ok, dumped} = Ecto.UUID.dump(org_id)

    query =
      "SELECT username, resource_id, resource_name, operation_id, ip_address, description " <>
        "FROM events WHERE org_id = $1 ORDER BY id"

    assert Repo.query!(query, [dumped]).rows ==
             for({text, stored} <- texts, do: ["name#{text}" | List.duplicate(stored, 5)])
  end

  test "an event without a user, a description and a name of the resource", %{org_id: org_id} do
    consume(org_id, %{user_id: "", username: "somebody"})

    assert [event] = Audit.Event.all(%{org_id: org_id})
    assert %{user_id: nil, description: nil, resource_name: nil, username: "somebody"} = event

    answer = event |> Audit.Api.serialize_event() |> Event.encode() |> Event.decode()
    assert %{user_id: "", description: "", resource_name: "", username: "somebody"} = answer
  end

  test "metadata keeps its types", %{org_id: org_id} do
    metadata =
      ~s({"text":"a\\u0000b/<é😀","int":12345678901234567890,"float":1.5,"exp":1.0e30,) <>
        ~s("list":[1,"2",null,true],"nested":{"b":{},"a":[]},"":"empty"})

    metadata = String.replace(metadata, "\\u0000", "-")
    consume(org_id, %{metadata: metadata})

    assert [event] = Audit.Event.all(%{org_id: org_id})

    assert event.metadata == %{
             "text" => "a-b/<é😀",
             "int" => 12_345_678_901_234_567_890,
             "float" => 1.5,
             "exp" => 1.0e30,
             "list" => [1, "2", nil, true],
             "nested" => %{"a" => [], "b" => %{}},
             "" => "empty"
           }
  end

  test "metadata that is not JSON stops the message, and nothing is stored", %{org_id: org_id} do
    for metadata <- ["", "{", "{\"a\":}", "not json"] do
      assert_raise Poison.SyntaxError, fn -> consume(org_id, %{metadata: metadata}) end
    end

    assert Audit.Event.all(%{org_id: org_id}) == []
  end

  test "one event is one query, one page of the list is one query", %{org_id: org_id} do
    # The first event also asks for the features and the name of the user
    consume(org_id, %{username: "somebody"})

    assert queries(fn -> consume(org_id, %{username: "somebody"}) end) == 1
    assert queries(fn -> Audit.Event.paginated(%{org_id: org_id}, %{page_size: 1}) end) == 1
    assert queries(fn -> Audit.Event.all(%{org_id: org_id}) end) == 1
  end

  defp queries(fun) do
    test = self()
    ref = make_ref()

    :telemetry.attach(
      "count-queries",
      [:audit, :repo, :query],
      fn _event, _measurements, _metadata, _config -> send(test, ref) end,
      nil
    )

    fun.()
    :telemetry.detach("count-queries")
    count(ref, 0)
  end

  defp count(ref, n) do
    receive do
      ^ref -> count(ref, n + 1)
    after
      0 -> n
    end
  end

  defp consume(org_id, fields) do
    message =
      %Event{
        org_id: org_id,
        user_id: Ecto.UUID.generate(),
        operation_id: Ecto.UUID.generate(),
        timestamp: %Google.Protobuf.Timestamp{seconds: 1_522_754_259},
        metadata: "{}"
      }
      |> Map.merge(fields)
      |> Event.encode()

    {:ok, _event} = Audit.Consumer.handle_message(message)
  end
end
