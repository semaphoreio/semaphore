defmodule Audit.Streamer.FileFormatterTest do
  @moduledoc """
  The exported files, byte by byte: other programs read them. The events go through the
  database first, as they do in the service.
  """
  use Support.DataCase

  alias Audit.Streamer.FileFormatter

  @header "resource,operation,medium,user_id,username,resource_id,resource_name,ip_address," <>
            "metadata,timestamp\r\n"

  @user "7f3a4c1e-6a51-4a0e-8f0b-6a3f5d1f2b10"

  # What is stored, and the line of the file
  @lines [
    {%{}, "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,{},2018-04-03 11:17:39Z\r\n"},
    {%{user_id: nil, username: nil, resource_id: nil, resource_name: nil, ip_address: nil},
     "Secret,Added,Web,,,,,,{},2018-04-03 11:17:40Z\r\n"},
    {%{username: "", resource_id: "", resource_name: "", ip_address: ""},
     "Secret,Added,Web,#{@user},,,,,{},2018-04-03 11:17:41Z\r\n"},
    {%{resource_name: "a,b"},
     "Secret,Added,Web,#{@user},name,id,\"a,b\",192.0.2.1,{},2018-04-03 11:17:42Z\r\n"},
    {%{resource_name: "say \"hi\""},
     "Secret,Added,Web,#{@user},name,id,\"say \"\"hi\"\"\",192.0.2.1,{},2018-04-03 11:17:43Z\r\n"},
    {%{resource_name: "\""},
     "Secret,Added,Web,#{@user},name,id,\"\"\"\",192.0.2.1,{},2018-04-03 11:17:44Z\r\n"},
    {%{resource_name: "line\nbreak"},
     "Secret,Added,Web,#{@user},name,id,\"line\nbreak\",192.0.2.1,{},2018-04-03 11:17:45Z\r\n"},
    {%{resource_name: "line\r\nbreak\r"},
     "Secret,Added,Web,#{@user},name,id,\"line\r\nbreak\r\",192.0.2.1,{},2018-04-03 11:17:46Z\r\n"},
    {%{resource_name: "\ttab ; semicolon 'single'"},
     "Secret,Added,Web,#{@user},name,id,\ttab ; semicolon 'single',192.0.2.1,{},2018-04-03 11:17:47Z\r\n"},
    {%{resource_name: "  spaces  "},
     "Secret,Added,Web,#{@user},name,id,  spaces  ,192.0.2.1,{},2018-04-03 11:17:48Z\r\n"},
    {%{username: "=1+1", resource_name: "+2", resource_id: "-3", ip_address: "@4"},
     "Secret,Added,Web,#{@user},=1+1,-3,+2,@4,{},2018-04-03 11:17:49Z\r\n"},
    {%{resource_name: "Ünï ☃ 漢字 👩\u200D👩\u200D👧 \u2028\u00a0"},
     "Secret,Added,Web,#{@user},name,id,Ünï ☃ 漢字 👩\u200D👩\u200D👧 \u2028\u00A0,192.0.2.1,{},2018-04-03 11:17:50Z\r\n"},
    {%{resource_name: "e\u0301 \u200b \u202e"},
     "Secret,Added,Web,#{@user},name,id,e\u0301 \u200B \u202E,192.0.2.1,{},2018-04-03 11:17:51Z\r\n"},
    {%{resource_name: "\u0001\u001f\u007f\u0080"},
     "Secret,Added,Web,#{@user},name,id,\x01\x1F\d\u0080,192.0.2.1,{},2018-04-03 11:17:52Z\r\n"},
    {%{ip_address: "2001:db8::1", resource_id: "7f3a4c1e/x:y"},
     "Secret,Added,Web,#{@user},name,7f3a4c1e/x:y,secret,2001:db8::1,{},2018-04-03 11:17:53Z\r\n"},
    {%{metadata: %{"b" => 1, "a" => "x", "B" => true, "ab" => nil, "" => false}},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,\"{\"\"b\"\":1,\"\"ab\"\":null,\"\"a\"\":\"\"x\"\",\"\"B\"\":true,\"\"\"\":false}\",2018-04-03 11:17:54Z\r\n"},
    {%{metadata: %{"text" => "a/b <c> & \"d\" \\ 'e', \n\r\t\b\f"}},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,\"{\"\"text\"\":\"\"a/b <c> & \\\"\"d\\\"\" \\\\ 'e', \\n\\r\\t\\b\\f\"\"}\",2018-04-03 11:17:55Z\r\n"},
    {%{metadata: %{"text" => "é ☃ 漢字 😀 \u2028\u2029 \u007f \u0001 \u001f \u0080"}},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,\"{\"\"text\"\":\"\"é ☃ 漢字 😀 \u2028\u2029 \d \\u0001 \\u001F \u0080\"\"}\",2018-04-03 11:17:56Z\r\n"},
    {%{metadata: %{"list" => [1, "2", [], %{}], "map" => %{"z" => %{"y" => 1}, "a" => 2}}},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,\"{\"\"map\"\":{\"\"z\"\":{\"\"y\"\":1},\"\"a\"\":2},\"\"list\"\":[1,\"\"2\"\",[],{}]}\",2018-04-03 11:17:57Z\r\n"},
    {%{
       metadata: %{
         "int" => 12_345_678_901_234_567_890,
         "neg" => -1,
         "float" => 1.5,
         "exp" => 1.0e30
       }
     },
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,\"{\"\"neg\"\":-1,\"\"int\"\":12345678901234567890,\"\"float\"\":1.5,\"\"exp\"\":1.0e30}\",2018-04-03 11:17:58Z\r\n"},
    {%{metadata: %{"small" => 0.001, "one" => 1.0, "third" => 0.3333333333333333, "e" => 1.0e16}},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,\"{\"\"third\"\":0.3333333333333333,\"\"small\"\":0.001,\"\"one\"\":1.0,\"\"e\"\":1.0e16}\",2018-04-03 11:17:59Z\r\n"},
    {%{metadata: %{"ключ" => "é", "key,1" => "a\"b"}},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,\"{\"\"ключ\"\":\"\"é\"\",\"\"key,1\"\":\"\"a\\\"\"b\"\"}\",2018-04-03 11:18:00Z\r\n"},
    {%{metadata: nil},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,null,2018-04-03 11:18:01Z\r\n"},
    {%{resource: 21, operation: 9, medium: 3, description: "is not in the file"},
     "Group,Disabled,MCP,#{@user},name,id,secret,192.0.2.1,{},2018-04-03 11:18:02Z\r\n"},
    {%{timestamp: ~U[2035-12-31 23:59:59Z]},
     "Secret,Added,Web,#{@user},name,id,secret,192.0.2.1,{},2035-12-31 23:59:59Z\r\n"}
  ]

  test "the file" do
    org_id = Ecto.UUID.generate()

    for {{event, _line}, i} <- Enum.with_index(@lines) do
      defaults = %{
        org_id: org_id,
        user_id: @user,
        username: "name",
        resource: 6,
        operation: 0,
        medium: 0,
        resource_id: "id",
        resource_name: "secret",
        ip_address: "192.0.2.1",
        metadata: %{},
        timestamp: DateTime.from_unix!(1_522_754_259 + i)
      }

      {:ok, _} = defaults |> Map.merge(event) |> Audit.Event.create()
    end

    lines = for {_event, line} <- @lines, do: line

    assert %{org_id: org_id} |> Audit.Event.all() |> FileFormatter.csv() ==
             IO.iodata_to_binary([@header | lines])
  end

  # Up to 32 keys the order is the one of the terms, above it is internal to Erlang
  test "the order of the keys in the metadata" do
    metadata = Map.new(1..32, &{"key#{&1}", &1})

    keys =
      ~w(9 8 7 6 5 4 32 31 30 3 29 28 27 26 25 24 23 22 21 20 2 19 18 17 16 15 14 13 12 11 10 1)

    json = "{" <> Enum.map_join(keys, ",", &~s(""key#{&1}"":#{&1})) <> "}"

    {:ok, event} =
      Audit.Event.create(%{
        org_id: Ecto.UUID.generate(),
        resource: 6,
        operation: 0,
        medium: 0,
        metadata: metadata,
        timestamp: DateTime.from_unix!(1_522_754_259)
      })

    assert FileFormatter.csv([event]) ==
             @header <> ~s(Secret,Added,Web,,,,,,"#{json}",2018-04-03 11:17:39Z\r\n)
  end

  test "no events" do
    assert FileFormatter.csv([]) == ""
  end

  test "the name of the file" do
    name = fn first, last ->
      Audit.Streamer.Scheduler.new_file_name(
        %{timestamp: DateTime.from_unix!(first)},
        %{timestamp: DateTime.from_unix!(last)}
      )
    end

    assert name.(0, 86_399) == "AuditLog-1970-01-01T00:00:00-1970-01-01T23:59:59.csv"

    assert name.(1_522_754_259, 253_402_300_799) ==
             "AuditLog-2018-04-03T11:17:39-9999-12-31T23:59:59.csv"
  end
end
