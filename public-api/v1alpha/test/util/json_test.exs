defmodule PipelinesAPI.Util.JsonTest do
  use ExUnit.Case, async: true

  import Support.Messages, only: [build: 2]

  alias PipelinesAPI.Util.Json

  test "keys are written from the last to the first, whatever their type" do
    # Atoms that exist since the start of the VM come before the ones of this file, so a map
    # with these keys has another order on newer Erlang versions.
    assert Json.encode!(%{zz_first: 1, ok: 2, aa_last: 3, error: 4}) ==
             ~s({"zz_first":1,"ok":2,"error":4,"aa_last":3})

    assert Json.encode!(%{"b" => 1, "a" => %{d: nil, c: [%{y: true, x: 1.5}]}}) ==
             ~s({"b":1,"a":{"d":null,"c":[{"y":true,"x":1.5}]}})

    assert Json.encode!(%{2 => "b", 1 => "a"}) == ~s({"2":"b","1":"a"})
  end

  test "other values are written as before" do
    assert Json.encode!("a \"b\" </c> ć\n") == ~S("a \"b\" </c> ć\n")
    assert Json.encode!([]) == "[]"
    assert Json.encode!(%{}) == "{}"
    assert Json.encode!([:done, nil, true, 7]) == ~s(["done",null,true,7])
    assert Json.encode!(~U[2026-01-02 03:04:05Z]) == ~s("2026-01-02T03:04:05Z")
  end

  test "a message is written with its own fields" do
    queue = build(InternalApi.Plumber.Queue, name: "q", type: 1)

    assert Json.encode!(%{queue: queue}) ==
             ~s({"queue":{"type":1,"scope":"","queue_id":"","project_id":"",) <>
               ~s("organization_id":"","name":"q"}})
  end

  test "what can't be written raises" do
    assert_raise Poison.EncodeError, fn -> Json.encode!(%{a: {:b, 1}}) end
    assert_raise Poison.EncodeError, fn -> Json.encode!(<<255>>) end
  end
end
