defmodule InternalApi.Organization.ListRequest.Order do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Organization.ListRequest.Order",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:BY_NAME_ASC, 0)
  field(:BY_CREATION_TIME_ASC, 1)
end

defmodule InternalApi.Organization.Suspension.Reason do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Organization.Suspension.Reason",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:INSUFFICIENT_FUNDS, 0)
  field(:ACCOUNT_AT_RISK, 1)
  field(:VIOLATION_OF_TOS, 2)
end

defmodule InternalApi.Organization.Member.Role do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Organization.Member.Role",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:MEMBER, 0)
  field(:OWNER, 1)
  field(:ADMIN, 2)
end

defmodule InternalApi.Organization.Quota.Type do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Organization.Quota.Type",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:MAX_PEOPLE_IN_ORG, 0)
  field(:MAX_PARALELLISM_IN_ORG, 1)
  field(:MAX_PROJECTS_IN_ORG, 7)
  field(:MAX_PARALLEL_E1_STANDARD_2, 2)
  field(:MAX_PARALLEL_E1_STANDARD_4, 3)
  field(:MAX_PARALLEL_E1_STANDARD_8, 4)
  field(:MAX_PARALLEL_A1_STANDARD_4, 5)
  field(:MAX_PARALLEL_A1_STANDARD_8, 6)
end

defmodule InternalApi.Organization.OrganizationContact.ContactType do
  @moduledoc false

  use Protobuf,
    enum: true,
    full_name: "InternalApi.Organization.OrganizationContact.ContactType",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:CONTACT_TYPE_UNSPECIFIED, 0)
  field(:CONTACT_TYPE_MAIN, 1)
  field(:CONTACT_TYPE_FINANCES, 2)
  field(:CONTACT_TYPE_SECURITY, 3)
end

defmodule InternalApi.Organization.DescribeRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.DescribeRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:org_username, 2, type: :string, json_name: "orgUsername")
  field(:include_quotas, 3, type: :bool, json_name: "includeQuotas")
end

defmodule InternalApi.Organization.DescribeResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.DescribeResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:organization, 2, type: InternalApi.Organization.Organization)
end

defmodule InternalApi.Organization.DescribeManyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.DescribeManyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_ids, 1, repeated: true, type: :string, json_name: "orgIds")
end

defmodule InternalApi.Organization.DescribeManyResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.DescribeManyResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:organizations, 1, repeated: true, type: InternalApi.Organization.Organization)
end

defmodule InternalApi.Organization.ListRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ListRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:user_id, 2, type: :string, json_name: "userId")
  field(:created_at_gt, 3, type: Google.Protobuf.Timestamp, json_name: "createdAtGt")
  field(:order, 4, type: InternalApi.Organization.ListRequest.Order, enum: true)
  field(:page_size, 5, type: :int32, json_name: "pageSize")
  field(:page_token, 6, type: :string, json_name: "pageToken")
end

defmodule InternalApi.Organization.ListResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ListResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:organizations, 2, repeated: true, type: InternalApi.Organization.Organization)
  field(:next_page_token, 3, type: :string, json_name: "nextPageToken")
end

defmodule InternalApi.Organization.CreateRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.CreateRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:creator_id, 1, type: :string, json_name: "creatorId")
  field(:organization_name, 2, type: :string, json_name: "organizationName")
  field(:organization_username, 3, type: :string, json_name: "organizationUsername")
end

defmodule InternalApi.Organization.CreateResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.CreateResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:organization, 2, type: InternalApi.Organization.Organization)
end

defmodule InternalApi.Organization.CreateWithQuotasRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.CreateWithQuotasRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:organization, 1, type: InternalApi.Organization.Organization)
  field(:quotas, 2, repeated: true, type: InternalApi.Organization.Quota)
end

defmodule InternalApi.Organization.CreateWithQuotasResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.CreateWithQuotasResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:organization, 1, type: InternalApi.Organization.Organization)
end

defmodule InternalApi.Organization.UpdateRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.UpdateRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:organization, 1, type: InternalApi.Organization.Organization)
end

defmodule InternalApi.Organization.UpdateResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.UpdateResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: Google.Rpc.Status)
  field(:organization, 2, type: InternalApi.Organization.Organization)
end

defmodule InternalApi.Organization.IsValidResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.IsValidResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:is_valid, 1, type: :bool, json_name: "isValid")
  field(:errors, 2, type: :string)
end

defmodule InternalApi.Organization.IsMemberRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.IsMemberRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:user_id, 1, type: :string, json_name: "userId")
  field(:org_id, 3, type: :string, json_name: "orgId")
  field(:org_username, 4, type: :string, json_name: "orgUsername")
end

defmodule InternalApi.Organization.IsMemberResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.IsMemberResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:is_member, 2, type: :bool, json_name: "isMember")
end

defmodule InternalApi.Organization.IsOwnerRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.IsOwnerRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:user_id, 1, type: :string, json_name: "userId")
  field(:org_id, 2, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.IsOwnerResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.IsOwnerResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:is_owner, 2, type: :bool, json_name: "isOwner")
end

defmodule InternalApi.Organization.MakeOwnerRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.MakeOwnerRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:owner_id, 2, type: :string, json_name: "ownerId")
end

defmodule InternalApi.Organization.MembersRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.MembersRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:org_username, 2, type: :string, json_name: "orgUsername")
  field(:only_members, 3, type: :bool, json_name: "onlyMembers")
  field(:name_contains, 4, type: :string, json_name: "nameContains")
end

defmodule InternalApi.Organization.MembersResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.MembersResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: InternalApi.ResponseStatus)
  field(:members, 2, repeated: true, type: InternalApi.Organization.Member)

  field(:not_logged_in_members, 3,
    repeated: true,
    type: InternalApi.Organization.Member,
    json_name: "notLoggedInMembers"
  )
end

defmodule InternalApi.Organization.AddMemberRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.AddMemberRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:creator_id, 2, type: :string, json_name: "creatorId")
  field(:username, 3, type: :string)
end

defmodule InternalApi.Organization.AddMemberResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.AddMemberResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: Google.Rpc.Status)
  field(:member, 2, type: InternalApi.Organization.Member)
end

defmodule InternalApi.Organization.AddMembersRequest.MemberData do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.AddMembersRequest.MemberData",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:github_username, 1, type: :string, json_name: "githubUsername")
  field(:github_uid, 2, type: :string, json_name: "githubUid")
  field(:invite_email, 3, type: :string, json_name: "inviteEmail")
end

defmodule InternalApi.Organization.AddMembersRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.AddMembersRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:creator_id, 2, type: :string, json_name: "creatorId")

  field(:members_data, 3,
    repeated: true,
    type: InternalApi.Organization.AddMembersRequest.MemberData,
    json_name: "membersData"
  )
end

defmodule InternalApi.Organization.AddMembersResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.AddMembersResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:members, 1, repeated: true, type: InternalApi.Organization.Member)
end

defmodule InternalApi.Organization.DeleteMemberRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.DeleteMemberRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:membership_id, 3, type: :string, json_name: "membershipId")
  field(:user_id, 4, type: :string, json_name: "userId")
end

defmodule InternalApi.Organization.DeleteMemberResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.DeleteMemberResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: Google.Rpc.Status)
end

defmodule InternalApi.Organization.SuspendRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.SuspendRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:origin, 2, type: :string)
  field(:description, 3, type: :string)
  field(:reason, 4, type: InternalApi.Organization.Suspension.Reason, enum: true)
end

defmodule InternalApi.Organization.SuspendResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.SuspendResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: Google.Rpc.Status)
end

defmodule InternalApi.Organization.SetOpenSourceRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.SetOpenSourceRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.SetOpenSourceResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.SetOpenSourceResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:organization, 1, type: InternalApi.Organization.Organization)
end

defmodule InternalApi.Organization.UnsuspendRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.UnsuspendRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:origin, 3, type: :string)
  field(:description, 2, type: :string)
  field(:reason, 4, type: InternalApi.Organization.Suspension.Reason, enum: true)
end

defmodule InternalApi.Organization.UnsuspendResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.UnsuspendResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: Google.Rpc.Status)
end

defmodule InternalApi.Organization.VerifyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.VerifyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.ListSuspensionsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ListSuspensionsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.ListSuspensionsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ListSuspensionsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:status, 1, type: Google.Rpc.Status)
  field(:suspensions, 2, repeated: true, type: InternalApi.Organization.Suspension)
end

defmodule InternalApi.Organization.DestroyRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.DestroyRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.Organization do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.Organization",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_username, 1, type: :string, json_name: "orgUsername")
  field(:created_at, 2, type: Google.Protobuf.Timestamp, json_name: "createdAt")
  field(:avatar_url, 3, type: :string, json_name: "avatarUrl")
  field(:org_id, 4, type: :string, json_name: "orgId")
  field(:name, 5, type: :string)
  field(:owner_id, 6, type: :string, json_name: "ownerId")
  field(:suspended, 7, type: :bool)
  field(:open_source, 9, type: :bool, json_name: "openSource")
  field(:verified, 10, type: :bool)
  field(:restricted, 11, type: :bool)
  field(:ip_allow_list, 12, repeated: true, type: :string, json_name: "ipAllowList")
  field(:allowed_id_providers, 13, repeated: true, type: :string, json_name: "allowedIdProviders")
  field(:deny_member_workflows, 14, type: :bool, json_name: "denyMemberWorkflows")
  field(:deny_non_member_workflows, 15, type: :bool, json_name: "denyNonMemberWorkflows")
  field(:quotas, 8, repeated: true, type: InternalApi.Organization.Quota)
  field(:settings, 16, repeated: true, type: InternalApi.Organization.OrganizationSetting)
end

defmodule InternalApi.Organization.Suspension do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.Suspension",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:origin, 1, type: :string)
  field(:description, 2, type: :string)
  field(:reason, 3, type: InternalApi.Organization.Suspension.Reason, enum: true)
  field(:created_at, 4, type: Google.Protobuf.Timestamp, json_name: "createdAt")
end

defmodule InternalApi.Organization.Member do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.Member",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:screen_name, 1, type: :string, json_name: "screenName")
  field(:avatar_url, 2, type: :string, json_name: "avatarUrl")
  field(:user_id, 3, type: :string, json_name: "userId")
  field(:role, 4, type: InternalApi.Organization.Member.Role, enum: true)
  field(:invited_at, 5, type: Google.Protobuf.Timestamp, json_name: "invitedAt")
  field(:membership_id, 6, type: :string, json_name: "membershipId")
  field(:github_username, 7, type: :string, json_name: "githubUsername")
  field(:github_uid, 8, type: :string, json_name: "githubUid")
end

defmodule InternalApi.Organization.Quota do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.Quota",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:type, 1, type: InternalApi.Organization.Quota.Type, enum: true)
  field(:value, 2, type: :uint32)
end

defmodule InternalApi.Organization.OrganizationSetting do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationSetting",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:key, 1, type: :string)
  field(:value, 2, type: :string)
end

defmodule InternalApi.Organization.GetQuotasRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.GetQuotasRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:types, 2, repeated: true, type: InternalApi.Organization.Quota.Type, enum: true)
end

defmodule InternalApi.Organization.GetQuotaResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.GetQuotaResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:quotas, 1, repeated: true, type: InternalApi.Organization.Quota)
end

defmodule InternalApi.Organization.UpdateQuotasRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.UpdateQuotasRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:quotas, 2, repeated: true, type: InternalApi.Organization.Quota)
end

defmodule InternalApi.Organization.UpdateQuotasResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.UpdateQuotasResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:quotas, 1, repeated: true, type: InternalApi.Organization.Quota)
end

defmodule InternalApi.Organization.RepositoryIntegratorsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.RepositoryIntegratorsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.RepositoryIntegratorsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.RepositoryIntegratorsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:primary, 1, type: InternalApi.RepositoryIntegrator.IntegrationType, enum: true)

  field(:enabled, 2,
    repeated: true,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    enum: true
  )

  field(:available, 3,
    repeated: true,
    type: InternalApi.RepositoryIntegrator.IntegrationType,
    enum: true
  )
end

defmodule InternalApi.Organization.FetchOrganizationContactsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.FetchOrganizationContactsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.FetchOrganizationContactsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.FetchOrganizationContactsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_contacts, 1,
    repeated: true,
    type: InternalApi.Organization.OrganizationContact,
    json_name: "orgContacts"
  )
end

defmodule InternalApi.Organization.ModifyOrganizationContactRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ModifyOrganizationContactRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_contact, 1,
    type: InternalApi.Organization.OrganizationContact,
    json_name: "orgContact"
  )
end

defmodule InternalApi.Organization.ModifyOrganizationContactResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ModifyOrganizationContactResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3
end

defmodule InternalApi.Organization.OrganizationContact do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationContact",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:type, 2, type: InternalApi.Organization.OrganizationContact.ContactType, enum: true)
  field(:name, 3, type: :string)
  field(:email, 4, type: :string)
  field(:phone, 5, type: :string)
end

defmodule InternalApi.Organization.FetchOrganizationSettingsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.FetchOrganizationSettingsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
end

defmodule InternalApi.Organization.FetchOrganizationSettingsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.FetchOrganizationSettingsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:settings, 1, repeated: true, type: InternalApi.Organization.OrganizationSetting)
end

defmodule InternalApi.Organization.ModifyOrganizationSettingsRequest do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ModifyOrganizationSettingsRequest",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:settings, 2, repeated: true, type: InternalApi.Organization.OrganizationSetting)
end

defmodule InternalApi.Organization.ModifyOrganizationSettingsResponse do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.ModifyOrganizationSettingsResponse",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:settings, 1, repeated: true, type: InternalApi.Organization.OrganizationSetting)
end

defmodule InternalApi.Organization.OrganizationCreated do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationCreated",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Organization.OrganizationDeleted do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationDeleted",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Organization.OrganizationUpdated do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationUpdated",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Organization.OrganizationBlocked do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationBlocked",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
  field(:reason, 3, type: InternalApi.Organization.Suspension.Reason, enum: true)
end

defmodule InternalApi.Organization.OrganizationSuspensionCreated do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationSuspensionCreated",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
  field(:reason, 3, type: InternalApi.Organization.Suspension.Reason, enum: true)
end

defmodule InternalApi.Organization.OrganizationSuspensionRemoved do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationSuspensionRemoved",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
  field(:reason, 3, type: InternalApi.Organization.Suspension.Reason, enum: true)
end

defmodule InternalApi.Organization.OrganizationUnblocked do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationUnblocked",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:timestamp, 2, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Organization.OrganizationDailyUpdate do
  @moduledoc false

  use Protobuf,
    full_name: "InternalApi.Organization.OrganizationDailyUpdate",
    protoc_gen_elixir_version: "0.17.1",
    syntax: :proto3

  field(:org_id, 1, type: :string, json_name: "orgId")
  field(:org_username, 2, type: :string, json_name: "orgUsername")
  field(:org_name, 3, type: :string, json_name: "orgName")
  field(:created_at, 4, type: Google.Protobuf.Timestamp, json_name: "createdAt")
  field(:projects_count, 5, type: :int32, json_name: "projectsCount")
  field(:member_count, 6, type: :int32, json_name: "memberCount")
  field(:invited_count, 7, type: :int32, json_name: "invitedCount")
  field(:owner_id, 8, type: :string, json_name: "ownerId")
  field(:owner_email, 9, type: :string, json_name: "ownerEmail")
  field(:owner_owned_orgs_count, 10, type: :int32, json_name: "ownerOwnedOrgsCount")
  field(:timestamp, 11, type: Google.Protobuf.Timestamp)
end

defmodule InternalApi.Organization.OrganizationService.Service do
  @moduledoc false

  use GRPC.Service,
    name: "InternalApi.Organization.OrganizationService",
    protoc_gen_elixir_version: "0.17.1"

  rpc(
    :Describe,
    InternalApi.Organization.DescribeRequest,
    InternalApi.Organization.DescribeResponse
  )

  rpc(
    :DescribeMany,
    InternalApi.Organization.DescribeManyRequest,
    InternalApi.Organization.DescribeManyResponse
  )

  rpc(:List, InternalApi.Organization.ListRequest, InternalApi.Organization.ListResponse)

  rpc(:Create, InternalApi.Organization.CreateRequest, InternalApi.Organization.CreateResponse)

  rpc(
    :CreateWithQuotas,
    InternalApi.Organization.CreateWithQuotasRequest,
    InternalApi.Organization.CreateWithQuotasResponse
  )

  rpc(:Update, InternalApi.Organization.UpdateRequest, InternalApi.Organization.UpdateResponse)

  rpc(:IsValid, InternalApi.Organization.Organization, InternalApi.Organization.IsValidResponse)

  rpc(
    :IsMember,
    InternalApi.Organization.IsMemberRequest,
    InternalApi.Organization.IsMemberResponse
  )

  rpc(:IsOwner, InternalApi.Organization.IsOwnerRequest, InternalApi.Organization.IsOwnerResponse)

  rpc(:MakeOwner, InternalApi.Organization.MakeOwnerRequest, Google.Protobuf.Empty)

  rpc(:Members, InternalApi.Organization.MembersRequest, InternalApi.Organization.MembersResponse)

  rpc(
    :AddMember,
    InternalApi.Organization.AddMemberRequest,
    InternalApi.Organization.AddMemberResponse
  )

  rpc(
    :AddMembers,
    InternalApi.Organization.AddMembersRequest,
    InternalApi.Organization.AddMembersResponse
  )

  rpc(
    :DeleteMember,
    InternalApi.Organization.DeleteMemberRequest,
    InternalApi.Organization.DeleteMemberResponse
  )

  rpc(:Suspend, InternalApi.Organization.SuspendRequest, InternalApi.Organization.SuspendResponse)

  rpc(
    :Unsuspend,
    InternalApi.Organization.UnsuspendRequest,
    InternalApi.Organization.UnsuspendResponse
  )

  rpc(:Verify, InternalApi.Organization.VerifyRequest, InternalApi.Organization.Organization)

  rpc(
    :SetOpenSource,
    InternalApi.Organization.SetOpenSourceRequest,
    InternalApi.Organization.SetOpenSourceResponse
  )

  rpc(
    :ListSuspensions,
    InternalApi.Organization.ListSuspensionsRequest,
    InternalApi.Organization.ListSuspensionsResponse
  )

  rpc(
    :UpdateQuotas,
    InternalApi.Organization.UpdateQuotasRequest,
    InternalApi.Organization.UpdateQuotasResponse
  )

  rpc(
    :GetQuotas,
    InternalApi.Organization.GetQuotasRequest,
    InternalApi.Organization.GetQuotaResponse
  )

  rpc(:Destroy, InternalApi.Organization.DestroyRequest, Google.Protobuf.Empty)

  rpc(
    :RepositoryIntegrators,
    InternalApi.Organization.RepositoryIntegratorsRequest,
    InternalApi.Organization.RepositoryIntegratorsResponse
  )

  rpc(
    :FetchOrganizationContacts,
    InternalApi.Organization.FetchOrganizationContactsRequest,
    InternalApi.Organization.FetchOrganizationContactsResponse
  )

  rpc(
    :ModifyOrganizationContact,
    InternalApi.Organization.ModifyOrganizationContactRequest,
    InternalApi.Organization.ModifyOrganizationContactResponse
  )

  rpc(
    :FetchOrganizationSettings,
    InternalApi.Organization.FetchOrganizationSettingsRequest,
    InternalApi.Organization.FetchOrganizationSettingsResponse
  )

  rpc(
    :ModifyOrganizationSettings,
    InternalApi.Organization.ModifyOrganizationSettingsRequest,
    InternalApi.Organization.ModifyOrganizationSettingsResponse
  )
end

defmodule InternalApi.Organization.OrganizationService.Stub do
  @moduledoc false

  use GRPC.Stub, service: InternalApi.Organization.OrganizationService.Service
end
