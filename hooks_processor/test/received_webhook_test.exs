defmodule HooksProcessor.ReceivedWebhookTest do
  @moduledoc """
  The publisher of these messages is deployed on its own schedule, and other services read the
  stored webhook, so both have to stay the same byte for byte.
  """

  use ExUnit.Case

  alias HooksProcessor.EctoRepo
  alias HooksProcessor.Hooks.Model.HooksQueries
  alias HooksProcessor.RabbitMQConsumer

  @repository_id "11111111-1111-4111-8111-111111111111"
  @project_id "22222222-2222-4222-8222-222222222222"
  @organization_id "33333333-3333-4333-8333-333333333333"

  # seconds: 1_700_000_000, nanos: 123_456_789
  @received_at <<0x0A, 11, 0x08, 0x80, 0xE2, 0xCF, 0xAA, 0x06, 0x10, 0x95, 0x9A, 0xEF, 0x3A>>

  setup do
    Test.Helpers.truncate_db()

    :ok
  end

  test "every field is decoded" do
    assert decode(message()) == %{
             received_at: ~U[2023-11-14 22:13:20.123456Z],
             webhook: %{"a" => 1},
             repository_id: @repository_id,
             project_id: @project_id,
             organization_id: @organization_id,
             webhook_signature: "sha256=00",
             webhook_raw_payload: ~s({ "a": 1 }),
             provider: "test"
           }
  end

  test "a field that isn't known here is ignored" do
    assert decode(message() <> field(15, "x")) == decode(message())
  end

  test "the webhook is stored as it was sent" do
    for {sent, stored} <- [
          {~s({}), ~s({})},
          {~s({"a":null,"b":[null,true,false]}), ~s({"a": null, "b": [null, true, false]})},
          {~s({"a":"","b":"  ","c":" x "}), ~s({"a": "", "b": "  ", "c": " x "})},
          {~s({"a":12345678901234567890123456789}), ~s({"a": 12345678901234567890123456789})},
          {~s({"a":-9223372036854775809}), ~s({"a": -9223372036854775809})},
          {~s({"a":1.0,"b":0.1,"c":1e2}), ~s({"a": 1.0, "b": 0.1, "c": 100.0})},
          {~s({"a":0.1234567890123456789}), ~s({"a": 0.12345678901234568})},
          {~s({"a":1,"a":2}), ~s({"a": 1})},
          {~s({"z":{"b":1,"a":2},"y":3}), ~s({"y": 3, "z": {"a": 2, "b": 1}})},
          {~s({"é":"日本 😀"}), ~s({"é": "日本 😀"})},
          {~S({"a":"\u00e9\ud83d\ude00\/\n\t\"\\"}), ~S({"a": "é😀/\n\t\"\\"})}
        ] do
      assert {:ok, decoded} = [webhook: sent] |> message() |> RabbitMQConsumer.decode_message()
      assert {:ok, hook} = HooksQueries.insert(decoded)
      assert row(hook.id) == {stored, "2023-11-14 22:13:20.123456", "processing", "test"}
      Test.Helpers.truncate_db()
    end
  end

  test "a message that can't be read is an error" do
    for bytes <- [
          "",
          "not protobuf",
          binary_part(message(), 0, 40),
          message(received_at: ""),
          message(webhook: ""),
          message(webhook: "{"),
          message(webhook: ~s({"a":1,})),
          message(webhook: ~s({"a":1} x)),
          message(webhook: "{\"a\":\"line\nbreak\"}"),
          message(webhook: ~S({"a":"\ud800"})),
          message(webhook: <<"{\"a\":\"", 0xFF, "\"}">>),
          message(payload: <<0xFF>>),
          message(signature: <<0xFF>>)
        ] do
      assert {:error, _} = RabbitMQConsumer.decode_message(bytes)
    end
  end

  test "a webhook that isn't an object is not stored" do
    for webhook <- ["null", "[1]", "1", ~s("text")] do
      assert {:ok, decoded} = [webhook: webhook] |> message() |> RabbitMQConsumer.decode_message()
      assert {:error, _} = HooksQueries.insert(decoded)
    end
  end

  # Without the keys that the protobuf library adds for itself. They aren't stored.
  defp decode(bytes) do
    assert {:ok, decoded} = RabbitMQConsumer.decode_message(bytes)

    Map.reject(decoded, fn {key, _value} -> String.starts_with?(to_string(key), "__") end)
  end

  defp message(changes \\ []) do
    Keyword.get(changes, :received_at, @received_at) <>
      field(2, Keyword.get(changes, :webhook, ~s({"a":1}))) <>
      field(3, @repository_id) <>
      field(4, @project_id) <>
      field(5, @organization_id) <>
      field(6, Keyword.get(changes, :signature, "sha256=00")) <>
      field(7, Keyword.get(changes, :payload, ~s({ "a": 1 })))
  end

  # A field of text, up to 127 bytes long, as it is on the wire
  defp field(number, text) when byte_size(text) < 128, do: <<number * 8 + 2, byte_size(text)>> <> text

  defp row(id) do
    query = "SELECT request::text, received_at::text, state, provider FROM workflows WHERE id = $1"
    %{rows: [row]} = EctoRepo.query!(query, [Ecto.UUID.dump!(id)])
    List.to_tuple(row)
  end
end
