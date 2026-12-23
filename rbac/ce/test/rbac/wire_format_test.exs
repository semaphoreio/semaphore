defmodule Rbac.WireFormatTest do
  @moduledoc """
  The bytes of each message this service sends or reads. Both ends of a call, and of a queue,
  can run different versions of the libraries, so the bytes must stay the same.
  """

  use ExUnit.Case, async: true

  alias Google.Protobuf.Timestamp
  alias InternalApi.Guard.AuthorizationEvent
  alias InternalApi.Organization
  alias InternalApi.Projecthub
  alias InternalApi.RBAC
  alias InternalApi.ResponseStatus
  alias InternalApi.User

  @permission %RBAC.Permission{id: "p", name: "a.b", description: "d", scope: :SCOPE_ORG}

  @role %RBAC.Role{
    id: "r",
    name: "Owner",
    description: "ö",
    scope: :SCOPE_ORG,
    permissions: ["a.b"],
    rbac_permissions: [@permission],
    readonly: true
  }

  @assignment %RBAC.RoleAssignment{
    role_id: "r",
    org_id: "o",
    project_id: "p",
    subject: %RBAC.Subject{subject_id: "s", subject_type: :SERVICE_ACCOUNT, display_name: "n"}
  }

  @messages [
    {%RBAC.ListUserPermissionsRequest{user_id: "u", org_id: "o", project_id: "p"},
     "0a017512016f1a0170"},
    {%RBAC.ListUserPermissionsResponse{user_id: "u", org_id: "o", permissions: ["a", "b"]},
     "0a017512016f220161220162"},
    {%RBAC.ListExistingPermissionsRequest{scope: :SCOPE_PROJECT}, "0802"},
    {%RBAC.ListExistingPermissionsResponse{permissions: [@permission]},
     "0a0d0a01701203612e621a01642001"},
    {%RBAC.AssignRoleRequest{role_assignment: @assignment, requester_id: "q"},
     "0a130a0172120808021201731a016e1a016f220170120171"},
    {%RBAC.AssignRoleRequest{role_assignment: %RBAC.RoleAssignment{subject: %RBAC.Subject{}}},
     "0a021200"},
    {%RBAC.AssignRoleResponse{}, ""},
    {%RBAC.RetractRoleRequest{role_assignment: @assignment, requester_id: "q"},
     "0a130a0172120808021201731a016e1a016f220170120171"},
    {%RBAC.RetractRoleResponse{}, ""},
    {%RBAC.ListRolesRequest{org_id: "o", scope: :SCOPE_ORG}, "0a016f1001"},
    {%RBAC.ListRolesResponse{roles: [@role]},
     "0a260a017212054f776e657220012a02c3b63203612e623a0d0a01701203612e621a016420015001"},
    {%RBAC.DescribeRoleRequest{org_id: "o", role_id: "r"}, "0a016f120172"},
    {%RBAC.DescribeRoleResponse{role: @role},
     "0a260a017212054f776e657220012a02c3b63203612e623a0d0a01701203612e621a016420015001"},
    {%RBAC.ListMembersRequest{
       org_id: "o",
       project_id: "p",
       member_name_contains: "n",
       page: %RBAC.ListMembersRequest.Page{page_no: 1, page_size: 300},
       member_has_role: "r",
       member_type: :SERVICE_ACCOUNT
     }, "0a016f1201701a016e2205080110ac022a01723002"},
    {%RBAC.ListMembersResponse{
       members: [
         %RBAC.ListMembersResponse.Member{
           subject: %RBAC.Subject{subject_id: "s", display_name: "n"},
           subject_role_bindings: [
             %RBAC.SubjectRoleBinding{
               role: @role,
               source: :ROLE_BINDING_SOURCE_MANUALLY,
               role_assigned_at: %Timestamp{seconds: 1_704_448_800}
             }
           ]
         }
       ],
       total_pages: 2
     },
     "0a3c0a061201731a016e1a320a260a017212054f776e657220012a02c3b63203612e623a0d0a01701203612e621a01642001500110011a0608a0a6dfac061002"},
    {%RBAC.CountMembersRequest{org_id: "o"}, "0a016f"},
    {%RBAC.CountMembersResponse{members: 128}, "088001"},
    {%RBAC.ListAccessibleOrgsRequest{user_id: "u"}, "0a0175"},
    {%RBAC.ListAccessibleOrgsResponse{org_ids: ["a", "b"]}, "0a01610a0162"},
    {%RBAC.ListAccessibleProjectsRequest{user_id: "u", org_id: "o"}, "0a017512016f"},
    {%RBAC.ListAccessibleProjectsResponse{project_ids: ["a", "b"]}, "0a01610a0162"},
    {%RBAC.ListSubjectsRequest{org_id: "o", subject_ids: ["a", "b"]}, "0a016f120161120162"},
    {%RBAC.ListSubjectsResponse{subjects: [%RBAC.Subject{subject_type: :GROUP}]}, "0a020801"},
    {%AuthorizationEvent{
       org_id: "o",
       project_id: "p",
       user_id: "u",
       timestamp: %Timestamp{seconds: 1_704_448_800, nanos: 999_999_000}
     }, "0a016f1201701a0175220c08a0a6dfac0610988cebdc03"},
    {%Organization.OrganizationCreated{org_id: "o", timestamp: %Timestamp{seconds: 1}},
     "0a016f12020801"},
    {%Organization.OrganizationDeleted{org_id: "o", timestamp: %Timestamp{nanos: 1}},
     "0a016f12021001"},
    {%Projecthub.ProjectDeleted{project_id: "p", org_id: "o"}, "0a01701a016f"},
    {%User.UserDeleted{user_id: "u"}, "0a0175"},
    {%Organization.DescribeRequest{org_id: "o"}, "0a016f"},
    {%Organization.DescribeResponse{
       status: %ResponseStatus{code: :OK},
       organization: %Organization.Organization{org_id: "o", owner_id: "u"}
     }, "0a00120622016f320175"},
    {%Organization.DescribeResponse{status: %ResponseStatus{code: :BAD_PARAM, message: "m"}},
     "0a05080112016d"},
    {%Projecthub.ListRequest{
       metadata: %Projecthub.RequestMeta{org_id: "o"},
       pagination: %Projecthub.PaginationRequest{page: 1, page_size: 100}
     }, "0a0322016f120408011064"},
    {%Projecthub.ListResponse{
       metadata: %Projecthub.ResponseMeta{
         status: %Projecthub.ResponseMeta.Status{code: :FAILED_PRECONDITION, message: "m"}
       },
       projects: [%Projecthub.Project{metadata: %Projecthub.Project.Metadata{id: "p", name: "n"}}]
     }, "0a073205080312016d1a080a060a016e120170"},
    {%User.DescribeRequest{user_id: "u"}, "120175"},
    {%User.DescribeManyRequest{user_ids: ["a", "b"]}, "0a01610a0162"},
    {%User.DescribeManyResponse{
       users: [%User.User{id: "u", name: "Jörg"}],
       status: %ResponseStatus{code: :OK}
     }, "0a0a0a01752a054ac3b672671200"},
    {%User.SearchUsersRequest{query: "q", limit: 50}, "0a01711032"},
    {%User.SearchUsersResponse{users: [%User.User{id: "u", name: "n"}]}, "0a060a01752a016e"}
  ]

  test "messages" do
    for {message, hex} <- @messages do
      bytes = Base.decode16!(hex, case: :lower)

      assert {message, Base.encode16(Protobuf.encode(message), case: :lower)} == {message, hex}
      assert message.__struct__.decode(bytes) == message
    end
  end

  test "fields that are not on the wire get their default" do
    assert %RBAC.AssignRoleRequest{requester_id: "", role_assignment: nil} =
             RBAC.AssignRoleRequest.decode("")

    assert %RBAC.RoleAssignment{role_id: "", project_id: "", subject: nil} =
             RBAC.RoleAssignment.decode("")

    assert %RBAC.Subject{subject_type: :USER, subject_id: ""} = RBAC.Subject.decode("")

    assert %RBAC.ListMembersRequest{member_type: :USER, page: nil} =
             RBAC.ListMembersRequest.decode("")

    assert %RBAC.ListRolesRequest{scope: :SCOPE_UNSPECIFIED} = RBAC.ListRolesRequest.decode("")

    assert %Organization.DescribeResponse{status: nil, organization: nil} =
             Organization.DescribeResponse.decode("")

    assert %ResponseStatus{code: :OK} = ResponseStatus.decode("")
  end

  test "a value that an enum doesn't know stays a number, and unknown fields are ignored" do
    assert RBAC.Subject.decode(<<0x08, 42>>).subject_type == 42
    assert RBAC.ListRolesRequest.decode(<<0x10, 9>>).scope == 9
    assert ResponseStatus.decode(<<0x08, 7>>).code == 7
    assert RBAC.CountMembersRequest.decode(<<0x0A, 1, ?o, 0xFA, 0x06, 1, ?x>>).org_id == "o"
  end

  test "an enum can be sent as a number" do
    assert Protobuf.encode(%RBAC.Role{scope: 1}) == Protobuf.encode(%RBAC.Role{scope: :SCOPE_ORG})
  end

  test "broken messages are refused" do
    for bytes <- [<<0x0A, 5, ?x>>, <<0x0A>>, <<0xFF>>] do
      assert_raise Protobuf.DecodeError, fn -> AuthorizationEvent.decode(bytes) end
    end
  end
end
