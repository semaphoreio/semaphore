defmodule Rbac.WireFormatTest do
  @moduledoc """
  The bytes of each message this service sends or reads. Both ends of a call, and of a queue,
  can run different versions of the libraries, so the bytes must stay the same.
  """

  use ExUnit.Case, async: true

  alias Google.Protobuf.Timestamp
  alias InternalApi.Audit
  alias InternalApi.Groups
  alias InternalApi.Guard.AuthorizationEvent
  alias InternalApi.Okta
  alias InternalApi.Organization
  alias InternalApi.Projecthub
  alias InternalApi.RBAC
  alias InternalApi.Repository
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

  @group %Groups.Group{id: "g", name: "n", description: "d", member_ids: ["a", "b"]}

  @integration %Okta.OktaIntegration{
    id: "i",
    org_id: "o",
    creator_id: "c",
    created_at: %Timestamp{seconds: 1},
    updated_at: %Timestamp{seconds: 2},
    idempotency_token: "t",
    saml_issuer: "s",
    sso_url: "u",
    jit_provisioning_enabled: true,
    session_expiration_minutes: 20_160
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
    {%Organization.DescribeRequest{org_username: "n"}, "12016e"},
    {%Organization.DescribeResponse{
       status: %ResponseStatus{code: :OK},
       organization: %Organization.Organization{org_id: "o", owner_id: "u"}
     }, "0a00120622016f320175"},
    {%Organization.DescribeResponse{status: %ResponseStatus{code: :BAD_PARAM, message: "m"}},
     "0a05080112016d"},
    {%Organization.UpdateRequest{
       organization: %Organization.Organization{
         org_id: "o",
         org_username: "n",
         created_at: %Timestamp{seconds: 1},
         suspended: true,
         ip_allow_list: ["1.2.3.4", ""],
         allowed_id_providers: ["api_token", "okta"],
         settings: [%Organization.OrganizationSetting{key: "k", value: ""}]
       }
     },
     "0a2e0a016e1202080122016f38016207312e322e332e3462006a096170695f746f6b656e6a046f6b74618201030a016b"},
    {%Organization.UpdateResponse{organization: %Organization.Organization{org_id: "o"}},
     "120322016f"},
    {%Projecthub.ProjectCreated{project_id: "p", org_id: "o"}, "0a01701a016f"},
    {%Projecthub.DescribeRequest{metadata: %Projecthub.RequestMeta{}, id: "p"}, "0a00120170"},
    {%Projecthub.DescribeResponse{
       metadata: %Projecthub.ResponseMeta{
         status: %Projecthub.ResponseMeta.Status{code: :NOT_FOUND, message: "m"}
       },
       project: %Projecthub.Project{
         metadata: %Projecthub.Project.Metadata{id: "p", name: "n", org_id: "o"},
         spec: %Projecthub.Project.Spec{
           repository: %Projecthub.Project.Spec.Repository{
             id: "r",
             name: "e",
             owner: "w",
             integration_type: :BITBUCKET
           }
         }
       }
     }, "0a073205080212016d121a0a090a016e12017022016f120d0a0b1201651a017758026a0172"},
    {%Repository.ListCollaboratorsRequest{repository_id: "r", page_token: "t"}, "0a0172120174"},
    {%Repository.ListCollaboratorsResponse{
       next_page_token: "t",
       collaborators: [
         %Repository.Collaborator{id: "1", login: "a", permission: :ADMIN},
         %Repository.Collaborator{id: "2", login: "b", permission: :READ}
       ]
     }, "0a060a01311201610a080a01321201621802120174"},
    {%RBAC.ModifyRoleRequest{
       role: %RBAC.Role{name: "n", inherited_role: @role, maps_to: %RBAC.Role{id: "m"}},
       requester_id: "q"
     },
     "0a3012016e42260a017212054f776e657220012a02c3b63203612e623a0d0a01701203612e621a0164200150014a030a016d120171"},
    {%RBAC.ModifyRoleResponse{role: @role},
     "0a260a017212054f776e657220012a02c3b63203612e623a0d0a01701203612e621a016420015001"},
    {%RBAC.DestroyRoleRequest{org_id: "o", role_id: "r", requester_id: "q"},
     "0a016f1201721a0171"},
    {%RBAC.DestroyRoleResponse{role_id: "r"}, "0a0172"},
    {%RBAC.SubjectsHaveRolesRequest{role_assignments: [@assignment, @assignment]},
     "0a130a0172120808021201731a016e1a016f2201700a130a0172120808021201731a016e1a016f220170"},
    {%RBAC.SubjectsHaveRolesResponse{
       has_roles: [
         %RBAC.SubjectsHaveRolesResponse.HasRole{role_assignment: @assignment, has_role: true},
         %RBAC.SubjectsHaveRolesResponse.HasRole{role_assignment: @assignment, has_role: false}
       ]
     },
     "0a170a130a0172120808021201731a016e1a016f22017010010a150a130a0172120808021201731a016e1a016f220170"},
    {%RBAC.RefreshCollaboratorsRequest{org_id: "o"}, "0a016f"},
    {%RBAC.RefreshCollaboratorsResponse{}, ""},
    {%Okta.SetUpRequest{
       idempotency_token: "t",
       org_id: "o",
       creator_id: "c",
       saml_certificate: "e",
       saml_issuer: "s",
       sso_url: "u",
       jit_provisioning_enabled: true,
       session_expiration_minutes: -1
     }, "0a017412016f1a01632201652a0173320175380140ffffffffffffffffff01"},
    {%Okta.SetUpResponse{integration: @integration},
     "0a200a016912016f1a0163220208012a0208023201743a0173420175480150c09d01"},
    {%Okta.GenerateScimTokenRequest{integration_id: "i"}, "0a0169"},
    {%Okta.GenerateScimTokenResponse{token: "t"}, "0a0174"},
    {%Okta.ListRequest{org_id: "o"}, "0a016f"},
    {%Okta.ListResponse{integrations: [@integration]},
     "0a200a016912016f1a0163220208012a0208023201743a0173420175480150c09d01"},
    {%Okta.ListUsersRequest{org_id: "o"}, "0a016f"},
    {%Okta.ListUsersResponse{user_ids: ["a", "b"]}, "0a01610a0162"},
    {%Okta.DestroyRequest{integration_id: "i", user_id: "u"}, "0a0169120175"},
    {%Okta.DestroyResponse{}, ""},
    {%Okta.SetUpMappingRequest{
       org_id: "o",
       default_role_id: "r",
       group_mapping: [%Okta.GroupMapping{semaphore_group_id: "g", okta_group_id: "h"}],
       role_mapping: [%Okta.RoleMapping{semaphore_role_id: "r", okta_role_id: "s"}]
     }, "0a016f1201721a060a016712016822060a0172120173"},
    {%Okta.SetUpMappingResponse{}, ""},
    {%Okta.DescribeMappingRequest{org_id: "o"}, "0a016f"},
    {%Okta.DescribeMappingResponse{
       default_role_id: "r",
       group_mapping: [%Okta.GroupMapping{semaphore_group_id: "g", okta_group_id: "h"}],
       role_mapping: [%Okta.RoleMapping{semaphore_role_id: "r", okta_role_id: "s"}]
     }, "0a017212060a01671201681a060a0172120173"},
    {%Groups.ListGroupsRequest{
       org_id: "o",
       group_id: "g",
       page: %Groups.ListGroupsRequest.Page{page_no: 1, page_size: 10}
     }, "0a016f1201671a040801100a"},
    {%Groups.ListGroupsResponse{groups: [@group], total_pages: 1},
     "0a0f0a016712016e1a01642201612201621001"},
    {%Groups.CreateGroupRequest{group: @group, org_id: "o", requester_id: "q"},
     "0a0f0a016712016e1a016422016122016212016f1a0171"},
    {%Groups.CreateGroupResponse{group: @group}, "0a0f0a016712016e1a0164220161220162"},
    {%Groups.ModifyGroupRequest{
       group: @group,
       org_id: "o",
       requester_id: "q",
       members_to_add: ["a"],
       members_to_remove: ["b"]
     }, "0a0f0a016712016e1a016422016122016212016f1a01712201612a0162"},
    {%Groups.ModifyGroupResponse{group: @group}, "0a0f0a016712016e1a0164220161220162"},
    {%Groups.DestroyGroupRequest{group_id: "g", requester_id: "q"}, "0a0167120171"},
    {%Groups.DestroyGroupResponse{}, ""},
    {%User.UserCreated{user_id: "u", timestamp: %Timestamp{seconds: 1}, invited: true},
     "0a0175120208011801"},
    {%User.UserUpdated{user_id: "u", timestamp: %Timestamp{seconds: 1}}, "0a017512020801"},
    {%User.UserJoinedOrganization{user_id: "u", org_id: "o", timestamp: %Timestamp{seconds: 1}},
     "0a017512016f1a020801"},
    {%User.UserLeftOrganization{user_id: "u", org_id: "o", timestamp: %Timestamp{seconds: 1}},
     "0a017512016f1a020801"},
    {%Audit.Event{
       resource: :Okta,
       operation: :Modified,
       user_id: "u",
       username: "n",
       org_id: "o",
       description: "d",
       operation_id: "i",
       metadata: "{}",
       medium: :API,
       timestamp: %Timestamp{seconds: 1}
     }, "081110021a017522016f32016e3a016442027b7d4a0208015201696801"},
    {%Audit.Event{resource: :Project, operation: :Added, medium: :Web}, ""}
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
    assert RBAC.ListMembersRequest.decode(<<0x30, 9>>).member_type == 9
    assert Repository.Collaborator.decode(<<0x18, 9>>).permission == 9
    assert RBAC.CountMembersRequest.decode(<<0x0A, 1, ?o, 0xFA, 0x06, 1, ?x>>).org_id == "o"
  end

  # Optional columns of the database are passed on as they are.
  test "a value that is missing is not on the wire" do
    integration = %Okta.OktaIntegration{idempotency_token: nil, session_expiration_minutes: nil}
    assert Protobuf.encode(integration) == ""

    assert Protobuf.encode(%Groups.Group{id: "g", description: nil}) == <<0x0A, 1, ?g>>
    assert Protobuf.encode(%Audit.Event{user_id: nil, org_id: nil, medium: nil}) == ""
    assert Protobuf.encode(%User.UserCreated{invited: nil}) == ""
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
