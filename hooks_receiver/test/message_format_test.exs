defmodule HooksReceiver.MessageFormatTest do
  @moduledoc """
  The consumer of these messages is deployed on its own schedule, so the encoding has to stay
  the same byte for byte.
  """

  use ExUnit.Case, async: true

  alias InternalApi.Hooks.ReceivedWebhook
  alias InternalApi.Organization.DescribeResponse

  @message %ReceivedWebhook{
    received_at: %Google.Protobuf.Timestamp{seconds: 1_700_000_000, nanos: 123_456_000},
    webhook: ~s({"a":1}),
    repository_id: "repo",
    project_id: "project",
    organization_id: "org",
    webhook_signature: "sig",
    webhook_raw_payload: ~s({ "a": 1 })
  }

  @encoded "0A0B0880E2CFAA0610" <>
             "8094EF3A" <>
             "12077B2261223A317D" <>
             "1A047265706F" <>
             "220770726F6A656374" <>
             "2A036F7267" <>
             "3203736967" <>
             "3A0A7B202261223A2031207D"

  test "encodes to the same bytes" do
    assert @message |> ReceivedWebhook.encode() |> Base.encode16() == @encoded
  end

  test "decodes from the same bytes" do
    assert @encoded |> Base.decode16!() |> ReceivedWebhook.decode() == @message
  end

  test "leaves empty fields out" do
    assert ReceivedWebhook.encode(%ReceivedWebhook{}) == ""
    assert ReceivedWebhook.encode(%ReceivedWebhook{webhook: "{}"}) == <<0x12, 2, "{}">>
  end

  test "reads a response with fields and enum values that are not known here" do
    # status { code: 7 }, organization { org_id: "org" }, unknown field 15: "x"
    bytes = <<0x0A, 2, 0x08, 7, 0x12, 5, 0x22, 3, "org", 0x7A, 1, "x">>

    assert %DescribeResponse{status: %{code: 7}, organization: organization} =
             DescribeResponse.decode(bytes)

    assert organization.org_id == "org"
    assert organization.suspended == false
    assert organization.created_at == nil
  end

  test "reads the default enum value and a missing submessage" do
    assert %DescribeResponse{status: %{code: :OK}, organization: nil} =
             DescribeResponse.decode(<<0x0A, 0>>)
  end
end
