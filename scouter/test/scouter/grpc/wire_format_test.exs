defmodule Scouter.Grpc.WireFormatTest do
  @moduledoc """
  The bytes on the wire are the contract with clients that use other versions
  of the gRPC and Protobuf libraries. The fixtures were encoded by protobuf 0.5.4.
  """
  use ExUnit.Case, async: true

  alias Google.Protobuf.Timestamp
  alias Grpc.Health.V1.{HealthCheckRequest, HealthCheckResponse}

  alias InternalApi.Scouter.{
    Context,
    Event,
    ListEventsRequest,
    ListEventsResponse,
    SignalRequest,
    SignalResponse
  }

  @context_hex "0a036f726712037573721a0370726a"
  @event_hex "0a03657674120f" <> @context_hex <> "1a060880e2cfaa06"

  defp context, do: %Context{organization_id: "org", user_id: "usr", project_id: "prj"}

  defp event do
    %Event{id: "evt", context: context(), occured_at: %Timestamp{seconds: 1_700_000_000}}
  end

  defp messages do
    [
      {context(), @context_hex},
      {event(), @event_hex},
      {%SignalRequest{context: context(), event_id: "evt"},
       "0a0f" <> @context_hex <> "1203657674"},
      {%SignalRequest{context: %Context{organization_id: "org"}, event_id: "evt"},
       "0a050a036f72671203657674"},
      {%SignalResponse{event: event()}, "0a1e" <> @event_hex},
      {%ListEventsRequest{context: context(), event_ids: ["a", "b"]},
       "0a0f" <> @context_hex <> "120161120162"},
      {%ListEventsRequest{context: %Context{}}, "0a00"},
      {%ListEventsResponse{events: [event(), event()]},
       "0a1e" <> @event_hex <> "0a1e" <> @event_hex},
      {%SignalRequest{}, ""},
      {%HealthCheckRequest{service: "svc"}, "0a03737663"}
    ]
  end

  test "messages encode to the same bytes as in older library versions" do
    for {message, hex} <- messages() do
      assert encode(message) == hex
    end
  end

  test "messages encoded by older library versions decode to the same values" do
    for {%module{} = message, hex} <- messages() do
      assert module |> decode(hex) |> encode() == hex
      assert decode(module, hex) == decode(module, encode(message))
    end

    assert %SignalRequest{event_id: "evt", context: context} =
             decode(SignalRequest, "0a0f" <> @context_hex <> "1203657674")

    assert %Context{organization_id: "org", user_id: "usr", project_id: "prj"} = context
  end

  test "unset fields decode to empty strings, empty lists and missing messages" do
    assert %Context{organization_id: "", user_id: "", project_id: ""} = decode(Context, "")
    assert %SignalRequest{event_id: "", context: nil} = decode(SignalRequest, "")
    assert %ListEventsRequest{event_ids: [], context: nil} = decode(ListEventsRequest, "")
    assert %Event{id: "", context: nil, occured_at: nil} = decode(Event, "")
  end

  test "the health status encodes to its number, given as a name or as a number" do
    assert encode(%HealthCheckResponse{status: 1}) == "0801"
    assert encode(%HealthCheckResponse{status: :SERVING}) == "0801"
    assert %HealthCheckResponse{status: :SERVING} = decode(HealthCheckResponse, "0801")
  end

  test "an unknown health status decodes to its number" do
    assert %HealthCheckResponse{status: 7} = decode(HealthCheckResponse, "0807")
  end

  test "a field added by a newer client does not prevent decoding" do
    assert %SignalRequest{event_id: "evt", context: nil} =
             decode(SignalRequest, "1203657674" <> "7a017a")
  end

  defp encode(message) do
    message |> Protobuf.encode() |> IO.iodata_to_binary() |> Base.encode16(case: :lower)
  end

  defp decode(module, hex) do
    hex |> Base.decode16!(case: :lower) |> module.decode()
  end
end
