defmodule Auth.WireFormatTest do
  @moduledoc """
  The bytes of each message this service sends or reads. Both ends of a call can run different
  versions of the libraries, so the bytes must stay the same.
  """

  use ExUnit.Case, async: true

  alias InternalApi.Auth.{
    AuthenticateRequest,
    AuthenticateResponse,
    AuthenticateWithCookieRequest
  }

  alias InternalApi.Organization.{DescribeRequest, DescribeResponse, Organization}
  alias InternalApi.ResponseStatus

  alias InternalApi.Feature.{
    Availability,
    Feature,
    ListOrganizationFeaturesRequest,
    ListOrganizationFeaturesResponse,
    ListOrganizationMachinesRequest,
    ListOrganizationMachinesResponse,
    Machine,
    OrganizationFeature,
    OrganizationMachine
  }

  @messages [
    {%AuthenticateRequest{token: "tökén"}, "0a0774c3b66bc3a96e"},
    {%AuthenticateWithCookieRequest{cookie: "cookie", remember_user_token: ""},
     "0a06636f6f6b6965"},
    {%AuthenticateResponse{
       authenticated: true,
       name: "n",
       user_id: "u",
       id_provider: :ID_PROVIDER_OKTA,
       ip_address: "203.0.113.9",
       user_agent: "a"
     }, "08011a016e2201752805320b3230332e302e3131332e393a0161"},
    {%AuthenticateResponse{}, ""},
    {%DescribeRequest{org_username: "rt"}, "12027274"},
    {%DescribeResponse{
       status: %ResponseStatus{code: :OK},
       organization: %Organization{
         org_id: "o",
         org_username: "rt",
         restricted: true,
         ip_allow_list: ["203.0.113.9", "2001:db8::/32"],
         allowed_id_providers: ["okta"]
       }
     },
     "0a00122b0a02727422016f5801620b3230332e302e3131332e39620d323030313a6462383a3a2f33326a046f6b7461"},
    {%DescribeResponse{status: %ResponseStatus{code: :BAD_PARAM, message: "m"}},
     "0a05080112016d"},
    {%ListOrganizationFeaturesRequest{org_id: "o"}, "0a016f"},
    {%ListOrganizationFeaturesResponse{
       organization_features: [
         %OrganizationFeature{
           feature: %Feature{type: "t", name: "n"},
           availability: %Availability{state: :ENABLED, quantity: 300}
         }
       ]
     }, "0a0f0a060a01741a016e1205080210ac02"},
    {%ListOrganizationMachinesRequest{org_id: "o"}, "0a016f"},
    {%ListOrganizationMachinesResponse{
       organization_machines: [
         %OrganizationMachine{
           machine: %Machine{
             type: "t",
             platform: :MAC,
             vcpu: "4",
             ram: "8",
             os_images: ["a", "b"]
           },
           availability: %Availability{state: :ZERO_STATE}
         }
       ]
     }, "0a170a110a017418012201342a013842016142016212020801"}
  ]

  test "messages" do
    for {message, hex} <- @messages do
      bytes = Base.decode16!(hex, case: :lower)

      assert Protobuf.encode(message) == bytes
      assert message.__struct__.decode(bytes) == message
    end
  end

  test "fields that are not on the wire get their default" do
    assert %AuthenticateResponse{
             authenticated: false,
             user_id: "",
             ip_address: "",
             id_provider: :ID_PROVIDER_UNSPECIFIED
           } = AuthenticateResponse.decode("")

    assert %DescribeResponse{status: nil, organization: nil} = DescribeResponse.decode("")
    assert %Availability{state: :HIDDEN, quantity: 0} = Availability.decode("")
  end

  test "a value that an enum doesn't know stays a number, and unknown fields are ignored" do
    assert AuthenticateResponse.decode(<<0x28, 42>>).id_provider == 42
    assert Availability.decode(<<0x08, 9>>).state == 9
    assert AuthenticateResponse.decode(<<0x08, 1, 0xFA, 0x06, 1, ?x>>).authenticated
  end

  test "an enum can be sent as a number" do
    assert Protobuf.encode(%AuthenticateResponse{id_provider: 5}) == <<0x28, 5>>
  end
end
