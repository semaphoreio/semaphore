defmodule PreFlightChecks.MessageFormatTest do
  @moduledoc """
  The bytes are the contract with services that run other library versions.
  The fixtures were encoded by protobuf 0.9.
  """
  use ExUnit.Case, async: true

  alias Google.Protobuf.Timestamp
  alias InternalApi.Organization.OrganizationDeleted
  alias InternalApi.PreFlightChecksHub, as: API
  alias InternalApi.Projecthub.ProjectDeleted

  @time %Timestamp{seconds: 1_700_000_000, nanos: 5}
  @time_hex "0880e2cfaa061005"

  defp messages do
    [
      {%OrganizationDeleted{org_id: "org", timestamp: @time}, "0a036f72671208" <> @time_hex},
      {%ProjectDeleted{project_id: "prj", org_id: "org", timestamp: @time},
       "0a0370726a1208" <> @time_hex <> "1a036f7267"},
      {%API.DescribeRequest{level: :EVERYTHING, organization_id: "org", project_id: "prj"},
       "080212036f72671a0370726a"},
      {%API.DescribeRequest{}, ""},
      {%API.ApplyRequest{
         level: :PROJECT,
         project_id: "prj",
         requester_id: "r",
         pre_flight_checks: %API.PreFlightChecks{
           project_pfc: %API.ProjectPFC{
             commands: ["", "a"],
             secrets: ["s"],
             agent: %API.Agent{machine_type: "e1", os_image: ""}
           }
         }
       }, "08011a0370726a2201722a1012" <> "0e" <> "0a000a0161120173" <> "3204" <> "0a026531"},
      {%API.DescribeResponse{
         status: %InternalApi.Status{code: :OK},
         pre_flight_checks: %API.PreFlightChecks{
           organization_pfc: %API.OrganizationPFC{commands: ["a"], created_at: @time}
         }
       }, "0a00120f0a0d0a01612a08" <> @time_hex},
      {%API.DestroyRequest{level: :ORGANIZATION, organization_id: "org", requester_id: "r"},
       "12036f7267220172"},
      {%API.DestroyResponse{status: %InternalApi.Status{code: :INVALID_ARGUMENT, message: "m"}},
       "0a05080312016d"}
    ]
  end

  test "messages encode to the same bytes as in older library versions" do
    for {%module{} = message, hex} <- messages() do
      assert message |> module.encode() |> Base.encode16(case: :lower) == hex
    end
  end

  test "messages encoded by older library versions decode to the same values" do
    for {%module{} = message, hex} <- messages() do
      assert decode(module, hex) == decode(module, Base.encode16(module.encode(message)))
      assert module |> decode(hex) |> module.encode() == Base.decode16!(hex, case: :mixed)
    end

    assert %API.DescribeRequest{level: :EVERYTHING, organization_id: "org", project_id: "prj"} =
             decode(API.DescribeRequest, "080212036f72671a0370726a")
  end

  test "missing fields decode to their default, and an unknown level to its number" do
    assert %API.DescribeRequest{level: :ORGANIZATION, organization_id: "", project_id: ""} =
             decode(API.DescribeRequest, "")

    assert %API.ApplyRequest{pre_flight_checks: nil} = decode(API.ApplyRequest, "")
    assert %API.DescribeRequest{level: 7} = decode(API.DescribeRequest, "0807")
    assert %OrganizationDeleted{org_id: "", timestamp: nil} = decode(OrganizationDeleted, "")
  end

  test "fields of a newer caller don't prevent decoding" do
    assert %ProjectDeleted{project_id: "prj", org_id: ""} =
             decode(ProjectDeleted, "0a0370726a" <> "7a017a")
  end

  defp decode(module, hex), do: hex |> Base.decode16!(case: :mixed) |> module.decode()
end
