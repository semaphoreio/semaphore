# credo:disable-for-this-file Credo.Check.Design.DuplicatedCode
defmodule Projecthub.Api.GrpcServerTest do
  use Projecthub.DataCase
  use ExVCR.Mock, adapter: ExVCR.Adapter.Hackney
  require Logger

  alias InternalApi.Projecthub.ProjectService.Stub
  alias Projecthub.Models.Project
  alias Projecthub.Models.User
  alias Projecthub.Models.Organization
  alias Projecthub.{RepoChecker, ParamsChecker, Fork, RepositoryHubClient}
  alias Projecthub.Api.GrpcServer

  setup do
    Support.FakeServices.stub_responses()
  end

  describe ".describe" do
    test "when parameters are correct => returns the project" do
      artifact_store_id = Ecto.UUID.generate()

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          artifact_store_id: artifact_store_id
        })

      repository = project.repository

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: "",
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: project.name
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response ==
               InternalApi.Projecthub.DescribeResponse.new(
                 metadata:
                   InternalApi.Projecthub.ResponseMeta.new(
                     api_version: "",
                     kind: "",
                     req_id: "",
                     org_id: "",
                     user_id: "12345678-1234-5678-1234-567812345678",
                     status: InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)
                   ),
                 project:
                   InternalApi.Projecthub.Project.new(
                     metadata:
                       InternalApi.Projecthub.Project.Metadata.new(
                         name: project.name,
                         id: project.id,
                         owner_id: project.creator_id,
                         org_id: project.organization_id,
                         description: project.description,
                         created_at: Google.Protobuf.Timestamp.new(seconds: DateTime.to_unix(project.created_at))
                       ),
                     spec:
                       InternalApi.Projecthub.Project.Spec.new(
                         repository:
                           InternalApi.Projecthub.Project.Spec.Repository.new(
                             id: repository.id,
                             url: repository.url,
                             name: repository.name,
                             owner: repository.owner,
                             forked_pull_requests:
                               InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                                 allowed_secrets: []
                               ),
                             run_on: [:TAGS, :BRANCHES, :DRAFT_PULL_REQUESTS],
                             pipeline_file: ".semaphore/semaphore.yml",
                             status:
                               InternalApi.Projecthub.Project.Spec.Repository.Status.new(
                                 pipeline_files: [
                                   InternalApi.Projecthub.Project.Spec.Repository.Status.PipelineFile.new(
                                     path: ".semaphore/semaphore.yml",
                                     level: :PIPELINE
                                   )
                                 ]
                               ),
                             whitelist:
                               InternalApi.Projecthub.Project.Spec.Repository.Whitelist.new(
                                 branches: ["master", "/feature-*/"],
                                 tags: []
                               ),
                             public: true,
                             connected: true,
                             pull_request_commit: :MERGE_COMMIT
                           ),
                         private: true,
                         public: false,
                         visibility: :PRIVATE,
                         custom_permissions: true,
                         debug_permissions: [:EMPTY],
                         attach_permissions: [],
                         artifact_store_id: artifact_store_id
                       ),
                     status:
                       InternalApi.Projecthub.Project.Status.new(
                         state: :READY,
                         cache: InternalApi.Projecthub.Project.Status.Cache.new(state: :INITIALIZING),
                         artifact_store: InternalApi.Projecthub.Project.Status.ArtifactStore.new(state: :READY),
                         repository: InternalApi.Projecthub.Project.Status.Repository.new(state: :INITIALIZING),
                         analysis: InternalApi.Projecthub.Project.Status.Analysis.new(state: :INITIALIZING),
                         permissions: InternalApi.Projecthub.Project.Status.Permissions.new(state: :INITIALIZING)
                       )
                   )
               )
    end

    test "when a detailed project is requested => returns the project with schedulers" do
      artifact_store_id = Ecto.UUID.generate()

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          artifact_store_id: artifact_store_id,
          permissions_setup: true
        })

      repository = project.repository

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: project.name,
          detailed: true
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response ==
               InternalApi.Projecthub.DescribeResponse.new(
                 metadata:
                   InternalApi.Projecthub.ResponseMeta.new(
                     api_version: "",
                     kind: "",
                     req_id: "",
                     org_id: project.organization_id,
                     user_id: "12345678-1234-5678-1234-567812345678",
                     status: InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)
                   ),
                 project:
                   InternalApi.Projecthub.Project.new(
                     metadata:
                       InternalApi.Projecthub.Project.Metadata.new(
                         name: project.name,
                         id: project.id,
                         owner_id: project.creator_id,
                         org_id: project.organization_id,
                         description: project.description,
                         created_at: Google.Protobuf.Timestamp.new(seconds: DateTime.to_unix(project.created_at))
                       ),
                     spec:
                       InternalApi.Projecthub.Project.Spec.new(
                         repository:
                           InternalApi.Projecthub.Project.Spec.Repository.new(
                             id: repository.id,
                             url: repository.url,
                             name: repository.name,
                             owner: repository.owner,
                             forked_pull_requests:
                               InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                                 allowed_secrets: []
                               ),
                             run_on: [:TAGS, :BRANCHES, :DRAFT_PULL_REQUESTS],
                             pipeline_file: ".semaphore/semaphore.yml",
                             status:
                               InternalApi.Projecthub.Project.Spec.Repository.Status.new(
                                 pipeline_files: [
                                   InternalApi.Projecthub.Project.Spec.Repository.Status.PipelineFile.new(
                                     path: ".semaphore/semaphore.yml",
                                     level: :PIPELINE
                                   )
                                 ]
                               ),
                             whitelist:
                               InternalApi.Projecthub.Project.Spec.Repository.Whitelist.new(
                                 branches: ["master", "/feature-*/"],
                                 tags: []
                               ),
                             public: true,
                             connected: true,
                             pull_request_commit: :MERGE_COMMIT
                           ),
                         schedulers: [],
                         private: true,
                         public: false,
                         visibility: :PRIVATE,
                         custom_permissions: true,
                         debug_permissions: [:EMPTY],
                         attach_permissions: [],
                         artifact_store_id: artifact_store_id
                       ),
                     status:
                       InternalApi.Projecthub.Project.Status.new(
                         state: :READY,
                         cache: InternalApi.Projecthub.Project.Status.Cache.new(state: :INITIALIZING),
                         artifact_store: InternalApi.Projecthub.Project.Status.ArtifactStore.new(state: :READY),
                         repository: InternalApi.Projecthub.Project.Status.Repository.new(state: :INITIALIZING),
                         analysis: InternalApi.Projecthub.Project.Status.Analysis.new(state: :INITIALIZING),
                         permissions: InternalApi.Projecthub.Project.Status.Permissions.new(state: :READY)
                       )
                   )
               )
    end

    test "when a detailed project is requested and just run is disabled => returns the project with schedulers" do
      artifact_store_id = Ecto.UUID.generate()

      FunRegistry.set!(
        Support.FakeServices.PeriodicSchedulerService,
        :list,
        InternalApi.PeriodicScheduler.ListResponse.new(
          status: InternalApi.Status.new(code: Google.Rpc.Code.value(:OK)),
          periodics: [
            InternalApi.PeriodicScheduler.Periodic.new(
              id: "12345678-1234-5678-1234-567812345678",
              name: "test",
              project_id: "12345678-1234-5678-1234-567812345678",
              reference: "refs/heads/master",
              at: "0 0 * * *",
              pipeline_file: ".semaphore/semaphore.yml",
              requester_id: "12345678-1234-5678-1234-567812345678",
              recurring: true,
              parameters: []
            )
          ]
        )
      )

      on_exit(fn ->
        FunRegistry.set!(
          Support.FakeServices.PeriodicSchedulerService,
          :list,
          InternalApi.PeriodicScheduler.ListResponse.new(
            status: InternalApi.Status.new(code: Google.Rpc.Code.value(:OK)),
            periodics: []
          )
        )
      end)

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          artifact_store_id: artifact_store_id,
          permissions_setup: true
        })

      repository = project.repository

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: project.name,
          detailed: true
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response ==
               InternalApi.Projecthub.DescribeResponse.new(
                 metadata:
                   InternalApi.Projecthub.ResponseMeta.new(
                     api_version: "",
                     kind: "",
                     req_id: "",
                     org_id: project.organization_id,
                     user_id: "12345678-1234-5678-1234-567812345678",
                     status: InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)
                   ),
                 project:
                   InternalApi.Projecthub.Project.new(
                     metadata:
                       InternalApi.Projecthub.Project.Metadata.new(
                         name: project.name,
                         id: project.id,
                         owner_id: project.creator_id,
                         org_id: project.organization_id,
                         description: project.description,
                         created_at: Google.Protobuf.Timestamp.new(seconds: DateTime.to_unix(project.created_at))
                       ),
                     spec:
                       InternalApi.Projecthub.Project.Spec.new(
                         repository:
                           InternalApi.Projecthub.Project.Spec.Repository.new(
                             id: repository.id,
                             url: repository.url,
                             name: repository.name,
                             owner: repository.owner,
                             forked_pull_requests:
                               InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                                 allowed_secrets: []
                               ),
                             run_on: [:TAGS, :BRANCHES, :DRAFT_PULL_REQUESTS],
                             pipeline_file: ".semaphore/semaphore.yml",
                             status:
                               InternalApi.Projecthub.Project.Spec.Repository.Status.new(
                                 pipeline_files: [
                                   InternalApi.Projecthub.Project.Spec.Repository.Status.PipelineFile.new(
                                     path: ".semaphore/semaphore.yml",
                                     level: :PIPELINE
                                   )
                                 ]
                               ),
                             whitelist:
                               InternalApi.Projecthub.Project.Spec.Repository.Whitelist.new(
                                 branches: ["master", "/feature-*/"],
                                 tags: []
                               ),
                             public: true,
                             connected: true,
                             pull_request_commit: :MERGE_COMMIT
                           ),
                         schedulers: [
                           InternalApi.Projecthub.Project.Spec.Scheduler.new(
                             id: "12345678-1234-5678-1234-567812345678",
                             name: "test",
                             branch: "master",
                             at: "0 0 * * *",
                             pipeline_file: ".semaphore/semaphore.yml",
                             status: :STATUS_ACTIVE
                           )
                         ],
                         private: true,
                         public: false,
                         visibility: :PRIVATE,
                         custom_permissions: true,
                         debug_permissions: [:EMPTY],
                         attach_permissions: [],
                         artifact_store_id: artifact_store_id
                       ),
                     status:
                       InternalApi.Projecthub.Project.Status.new(
                         state: :READY,
                         cache: InternalApi.Projecthub.Project.Status.Cache.new(state: :INITIALIZING),
                         artifact_store: InternalApi.Projecthub.Project.Status.ArtifactStore.new(state: :READY),
                         repository: InternalApi.Projecthub.Project.Status.Repository.new(state: :INITIALIZING),
                         analysis: InternalApi.Projecthub.Project.Status.Analysis.new(state: :INITIALIZING),
                         permissions: InternalApi.Projecthub.Project.Status.Permissions.new(state: :READY)
                       )
                   )
               )
    end

    test "when a detailed project is requested and just run is enabled => returns the project with schedulers" do
      artifact_store_id = Ecto.UUID.generate()

      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        availability = InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 10)

        InternalApi.Feature.ListOrganizationFeaturesResponse.new(
          organization_features: [
            [feature: %{type: "max_projects_in_org"}, availability: availability],
            [
              feature: %{type: "just_run"},
              availability: InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 1)
            ]
          ]
        )
      end)

      FunRegistry.set!(
        Support.FakeServices.PeriodicSchedulerService,
        :list,
        InternalApi.PeriodicScheduler.ListResponse.new(
          status: InternalApi.Status.new(code: Google.Rpc.Code.value(:OK)),
          periodics: [
            InternalApi.PeriodicScheduler.Periodic.new(
              id: "12345678-1234-5678-1234-567812345678",
              name: "test",
              description: "test description",
              project_id: "12345678-1234-5678-1234-567812345678",
              reference: "refs/heads/master",
              at: "",
              pipeline_file: ".semaphore/semaphore.yml",
              requester_id: "12345678-1234-5678-1234-567812345678",
              recurring: false,
              parameters: [
                InternalApi.PeriodicScheduler.Periodic.Parameter.new(
                  name: "parameter",
                  required: true,
                  description: "description",
                  default_value: "default_value",
                  options: ["default_value", "other_value"]
                )
              ]
            )
          ]
        )
      )

      on_exit(fn ->
        FunRegistry.set!(
          Support.FakeServices.PeriodicSchedulerService,
          :list,
          InternalApi.PeriodicScheduler.ListResponse.new(
            status: InternalApi.Status.new(code: Google.Rpc.Code.value(:OK)),
            periodics: []
          )
        )

        FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
          availability = InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 10)

          InternalApi.Feature.ListOrganizationFeaturesResponse.new(
            organization_features: [
              [feature: %{type: "max_projects_in_org"}, availability: availability]
            ]
          )
        end)
      end)

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          artifact_store_id: artifact_store_id,
          permissions_setup: true
        })

      repository = project.repository

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: project.name,
          detailed: true
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response ==
               InternalApi.Projecthub.DescribeResponse.new(
                 metadata:
                   InternalApi.Projecthub.ResponseMeta.new(
                     api_version: "",
                     kind: "",
                     req_id: "",
                     org_id: project.organization_id,
                     user_id: "12345678-1234-5678-1234-567812345678",
                     status: InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)
                   ),
                 project:
                   InternalApi.Projecthub.Project.new(
                     metadata:
                       InternalApi.Projecthub.Project.Metadata.new(
                         name: project.name,
                         id: project.id,
                         owner_id: project.creator_id,
                         org_id: project.organization_id,
                         description: project.description,
                         created_at: Google.Protobuf.Timestamp.new(seconds: DateTime.to_unix(project.created_at))
                       ),
                     spec:
                       InternalApi.Projecthub.Project.Spec.new(
                         repository:
                           InternalApi.Projecthub.Project.Spec.Repository.new(
                             id: repository.id,
                             url: repository.url,
                             name: repository.name,
                             owner: repository.owner,
                             forked_pull_requests:
                               InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                                 allowed_secrets: []
                               ),
                             run_on: [:TAGS, :BRANCHES, :DRAFT_PULL_REQUESTS],
                             pipeline_file: ".semaphore/semaphore.yml",
                             status:
                               InternalApi.Projecthub.Project.Spec.Repository.Status.new(
                                 pipeline_files: [
                                   InternalApi.Projecthub.Project.Spec.Repository.Status.PipelineFile.new(
                                     path: ".semaphore/semaphore.yml",
                                     level: :PIPELINE
                                   )
                                 ]
                               ),
                             whitelist:
                               InternalApi.Projecthub.Project.Spec.Repository.Whitelist.new(
                                 branches: ["master", "/feature-*/"],
                                 tags: []
                               ),
                             public: true,
                             connected: true,
                             pull_request_commit: :MERGE_COMMIT
                           ),
                         tasks: [
                           InternalApi.Projecthub.Project.Spec.Task.new(
                             id: "12345678-1234-5678-1234-567812345678",
                             name: "test",
                             description: "test description",
                             branch: "master",
                             at: "",
                             pipeline_file: ".semaphore/semaphore.yml",
                             status: :STATUS_ACTIVE,
                             recurring: false,
                             parameters: [
                               InternalApi.Projecthub.Project.Spec.Task.Parameter.new(
                                 name: "parameter",
                                 required: true,
                                 description: "description",
                                 default_value: "default_value",
                                 options: ["default_value", "other_value"]
                               )
                             ]
                           )
                         ],
                         private: true,
                         public: false,
                         visibility: :PRIVATE,
                         custom_permissions: true,
                         debug_permissions: [:EMPTY],
                         attach_permissions: [],
                         artifact_store_id: artifact_store_id
                       ),
                     status:
                       InternalApi.Projecthub.Project.Status.new(
                         state: :READY,
                         cache: InternalApi.Projecthub.Project.Status.Cache.new(state: :INITIALIZING),
                         artifact_store: InternalApi.Projecthub.Project.Status.ArtifactStore.new(state: :READY),
                         repository: InternalApi.Projecthub.Project.Status.Repository.new(state: :INITIALIZING),
                         analysis: InternalApi.Projecthub.Project.Status.Analysis.new(state: :INITIALIZING),
                         permissions: InternalApi.Projecthub.Project.Status.Permissions.new(state: :READY)
                       )
                   )
               )
    end

    test "when project is requested by id => returns the project" do
      {:ok, project} = Support.Factories.Project.create_with_repo()

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: "",
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: ""
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project.metadata.name == project.name
      assert response.project.metadata.id == project.id
      assert response.project.metadata.org_id == project.organization_id
      assert response.project.metadata.description == project.description
      assert response.project.spec.repository.url == project.repository.url
      assert response.project.spec.repository.name == project.repository.name
      assert response.project.spec.repository.owner == project.repository.owner
    end

    test "when detailed scheduler serialization fails => returns a failed describe response" do
      FunRegistry.set!(
        Support.FakeServices.PeriodicSchedulerService,
        :list,
        InternalApi.PeriodicScheduler.ListResponse.new(
          status:
            InternalApi.Status.new(
              code: Google.Rpc.Code.value(:INTERNAL),
              message: "Internal Server Error"
            )
        )
      )

      {:ok, project} = Support.Factories.Project.create_with_repo()

      {:ok, response} = describe_project(project, detailed: true)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: :FAILED_PRECONDITION,
                 message: "Failed to list schedulers: Internal Server Error"
               )
    end

    test "when detailed task serialization fails => returns a failed describe response" do
      enable_just_run_feature()

      FunRegistry.set!(
        Support.FakeServices.PeriodicSchedulerService,
        :list,
        InternalApi.PeriodicScheduler.ListResponse.new(
          status:
            InternalApi.Status.new(
              code: Google.Rpc.Code.value(:INTERNAL),
              message: "Internal Server Error"
            )
        )
      )

      {:ok, project} = Support.Factories.Project.create_with_repo()

      {:ok, response} = describe_project(project, detailed: true)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: :FAILED_PRECONDITION,
                 message: "Failed to list tasks: Internal Server Error"
               )
    end

    test "when a soft_deleted project is requested by id and soft_deleted param is true => returns the project" do
      {:ok, project} = Support.Factories.Project.create_with_repo()
      {:ok, _} = Project.soft_destroy(project, %User{github_token: "token"})

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: "",
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: "",
          soft_deleted: true
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      cut_timestamp = create_cut_timestamp()
      assert response.project.metadata.name =~ "#{project.name}-deleted-#{cut_timestamp}"
      assert response.project.metadata.id == project.id
      assert response.project.metadata.org_id == project.organization_id
      assert response.project.metadata.description == project.description
      assert response.project.spec.repository.url == project.repository.url
      assert response.project.spec.repository.name == project.repository.name
      assert response.project.spec.repository.owner == project.repository.owner
    end

    test "when the project is requested by id and valid org_id => returns a project" do
      {:ok, project} = Support.Factories.Project.create_with_repo()

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: ""
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project.metadata.name == project.name
      assert response.project.metadata.id == project.id
      assert response.project.metadata.org_id == project.organization_id
      assert response.project.metadata.description == project.description
      assert response.project.spec.repository.url == project.repository.url
      assert response.project.spec.repository.name == project.repository.name
      assert response.project.spec.repository.owner == project.repository.owner
    end

    test "when the project is requested by id and wrong org_id => returns a not found response" do
      {:ok, project} = Support.Factories.Project.create_with_repo()

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: Ecto.UUID.generate(),
              user_id: Ecto.UUID.generate()
            ),
          id: project.id,
          name: ""
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: :NOT_FOUND,
                 message: "project #{project.id} not found"
               )
    end

    test "when the project is requested by name and wrong org_id => returns a not found response" do
      {:ok, project} = Support.Factories.Project.create_with_repo()

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: Ecto.UUID.generate(),
              user_id: Ecto.UUID.generate()
            ),
          name: project.name
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: :NOT_FOUND,
                 message: "project #{project.name} not found"
               )
    end

    test "when the project is requested by name => returns the project" do
      {:ok, project} = Support.Factories.Project.create_with_repo()

      {:ok, _project_with_same_name} =
        Support.Factories.Project.create(%{
          name: project.name
        })

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: Ecto.UUID.generate()
            ),
          id: "",
          name: project.name
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project.metadata.name == project.name
      assert response.project.metadata.id == project.id
      assert response.project.metadata.org_id == project.organization_id
      assert response.project.metadata.description == project.description
      assert response.project.spec.repository.url == project.repository.url
      assert response.project.spec.repository.name == project.repository.name
      assert response.project.spec.repository.owner == project.repository.owner
    end

    test "when a soft_deleted project is requested by name and soft_deleted param is true => returns the project" do
      {:ok, project} = Support.Factories.Project.create_with_repo()
      {:ok, nil} = Project.soft_destroy(project, %User{github_token: "token"})
      {:ok, soft_deleted_project} = Project.find(project.id, true)

      {:ok, _project_with_same_name} =
        Support.Factories.Project.create(%{
          name: soft_deleted_project.name
        })

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: soft_deleted_project.organization_id,
              user_id: Ecto.UUID.generate()
            ),
          id: "",
          name: soft_deleted_project.name,
          soft_deleted: true
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      cut_timestamp = create_cut_timestamp()
      assert response.project.metadata.name == soft_deleted_project.name
      assert response.project.metadata.name =~ "#{project.name}-deleted-#{cut_timestamp}"
      assert response.project.metadata.id == soft_deleted_project.id
      assert response.project.metadata.org_id == soft_deleted_project.organization_id
      assert response.project.metadata.description == soft_deleted_project.description
      assert response.project.spec.repository.url == soft_deleted_project.repository.url
      assert response.project.spec.repository.name == soft_deleted_project.repository.name
      assert response.project.spec.repository.owner == soft_deleted_project.repository.owner
    end

    test "when the project description is empty => returns the project" do
      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          description: ""
        })

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: ""
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project.metadata.name == project.name
      assert response.project.metadata.id == project.id
      assert response.project.metadata.org_id == project.organization_id
      assert response.project.metadata.description == ""
      assert response.project.spec.repository.url == project.repository.url
      assert response.project.spec.repository.name == project.repository.name
      assert response.project.spec.repository.owner == project.repository.owner
    end

    test "when the project doesn't exist => returns a not found response" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: "",
          name: "myproject"
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response ==
               InternalApi.Projecthub.DescribeResponse.new(
                 metadata:
                   InternalApi.Projecthub.ResponseMeta.new(
                     api_version: "",
                     kind: "",
                     req_id: "",
                     org_id: org_id,
                     user_id: "12345678-1234-5678-1234-567812345678",
                     status:
                       InternalApi.Projecthub.ResponseMeta.Status.new(
                         code: :NOT_FOUND,
                         message: "project myproject not found"
                       )
                   )
               )
    end

    test "when the project doesn't exist and there is a retry => returns a not found response" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: "myproject",
          name: ""
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response ==
               InternalApi.Projecthub.DescribeResponse.new(
                 metadata:
                   InternalApi.Projecthub.ResponseMeta.new(
                     api_version: "",
                     kind: "",
                     req_id: "",
                     org_id: org_id,
                     user_id: "12345678-1234-5678-1234-567812345678",
                     status:
                       InternalApi.Projecthub.ResponseMeta.Status.new(
                         code: :NOT_FOUND,
                         message: "project myproject not found"
                       )
                   )
               )
    end

    test "when the project is soft deleted => returns a not found response" do
      org_id = Ecto.UUID.generate()
      {:ok, project} = Support.Factories.Project.create_with_repo(%{organization_id: org_id})
      {:ok, _} = Project.soft_destroy(project, %User{github_token: "token"})

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: "",
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: ""
        )

      {:ok, response} = Stub.describe(channel, request)

      assert response ==
               InternalApi.Projecthub.DescribeResponse.new(
                 metadata:
                   InternalApi.Projecthub.ResponseMeta.new(
                     api_version: "",
                     kind: "",
                     req_id: "",
                     org_id: "",
                     user_id: "12345678-1234-5678-1234-567812345678",
                     status:
                       InternalApi.Projecthub.ResponseMeta.Status.new(
                         code: :NOT_FOUND,
                         message: "project #{project.id} not found"
                       )
                   )
               )
    end
  end

  describe ".describe_many" do
    test "it returns the projects" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      {:ok, project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, project4} = Support.Factories.Project.create()
      {:ok, _project5} = Support.Factories.Project.create()

      # Project 3 should not be returned
      {:ok, _} = Project.soft_destroy(project3, %User{github_token: "token"})

      request =
        InternalApi.Projecthub.DescribeManyRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          ids: [project1.id, project2.id, project3.id, project4.id]
        )

      {:ok, response} = Stub.describe_many(channel, request)

      assert response.metadata ==
               InternalApi.Projecthub.ResponseMeta.new(
                 api_version: "",
                 kind: "",
                 req_id: "",
                 org_id: org_id,
                 user_id: "12345678-1234-5678-1234-567812345678",
                 status: InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)
               )

      assert Enum.count(response.projects) == 2

      names = Enum.map(response.projects, fn p -> p.metadata.name end)
      assert Enum.member?(names, project1.name)
      assert Enum.member?(names, project2.name)
    end

    test "it returns the soft_deleted projects when soft_deleted param is true" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      {:ok, project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      # Not soft deleted
      {:ok, project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, project4} = Support.Factories.Project.create()
      {:ok, _project5} = Support.Factories.Project.create()

      {:ok, _} = Project.soft_destroy(project1, %User{github_token: "token"})
      {:ok, _} = Project.soft_destroy(project2, %User{github_token: "token"})

      request =
        InternalApi.Projecthub.DescribeManyRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          ids: [project1.id, project2.id, project3.id, project4.id],
          soft_deleted: true
        )

      {:ok, response} = Stub.describe_many(channel, request)

      assert response.metadata ==
               InternalApi.Projecthub.ResponseMeta.new(
                 api_version: "",
                 kind: "",
                 req_id: "",
                 org_id: org_id,
                 user_id: "12345678-1234-5678-1234-567812345678",
                 status: InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)
               )

      assert Enum.count(response.projects) == 2

      cut_timestamp = create_cut_timestamp()
      names = Enum.map(response.projects, fn p -> p.metadata.name end)
      assert Enum.any?(names, fn name -> name =~ "#{project1.name}-deleted-#{cut_timestamp}" end)
      assert Enum.any?(names, fn name -> name =~ "#{project2.name}-deleted-#{cut_timestamp}" end)
      assert Enum.all?(names, fn name -> name =~ "-deleted-#{cut_timestamp}" end)
    end

    test "when there are no projects => returns empty list" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.DescribeManyRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: Ecto.UUID.generate(),
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          ids: [Ecto.UUID.generate()]
        )

      {:ok, response} = Stub.describe_many(channel, request)

      assert response.metadata.status.code == :OK
      assert Enum.empty?(response.projects)
    end
  end

  describe ".list" do
    test "returns a paginated project list" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _non_org_project} = Support.Factories.Project.create()

      request =
        InternalApi.Projecthub.ListRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          pagination:
            InternalApi.Projecthub.PaginationRequest.new(
              page: 1,
              page_size: 2
            )
        )

      {:ok, response} = Stub.list(channel, request)

      assert response.metadata.status.code == :OK

      assert response.pagination ==
               InternalApi.Projecthub.PaginationResponse.new(
                 page_number: 1,
                 page_size: 2,
                 total_entries: 3,
                 total_pages: 2
               )

      assert Enum.count(response.projects) == 2
    end

    test "returns a paginated project list of soft deleted projects" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      {:ok, project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _non_org_project} = Support.Factories.Project.create()

      {:ok, _} = Project.soft_destroy(project1, %User{github_token: "token"})
      {:ok, _} = Project.soft_destroy(project2, %User{github_token: "token"})

      request =
        InternalApi.Projecthub.ListRequest.new(
          soft_deleted: true,
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          pagination:
            InternalApi.Projecthub.PaginationRequest.new(
              page: 1,
              page_size: 2
            )
        )

      {:ok, response} = Stub.list(channel, request)

      assert response.metadata.status.code == :OK

      assert response.pagination ==
               InternalApi.Projecthub.PaginationResponse.new(
                 page_number: 1,
                 page_size: 2,
                 total_entries: 2,
                 total_pages: 1
               )

      assert Enum.count(response.projects) == 2
    end

    test "returns a paginated project list filtered by repo url" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      url = "git@github.com:myorg/projecthub.git"
      org_id = Ecto.UUID.generate()

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(
          %{
            organization_id: org_id
          },
          %{
            url: url
          }
        )

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(
          %{
            organization_id: org_id
          },
          %{
            url: url
          }
        )

      {:ok, _project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project4} =
        Support.Factories.Project.create_with_repo(%{}, %{
          url: url
        })

      request =
        InternalApi.Projecthub.ListRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          pagination:
            InternalApi.Projecthub.PaginationRequest.new(
              page: 1,
              page_size: 2
            ),
          repo_url: "git://github.com/myorg/projecthub.git"
        )

      {:ok, response} = Stub.list(channel, request)

      assert response.metadata.status.code == :OK

      assert response.pagination ==
               InternalApi.Projecthub.PaginationResponse.new(
                 page_number: 1,
                 page_size: 2,
                 total_entries: 2,
                 total_pages: 1
               )

      assert Enum.count(response.projects) == 2
    end

    test "returns precondition error when url is invalid" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      url = "git@foo.com:myorg/projecthub.git"
      org_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.ListRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          pagination:
            InternalApi.Projecthub.PaginationRequest.new(
              page: 1,
              page_size: 2
            ),
          repo_url: url
        )

      {:ok, response} = Stub.list(channel, request)

      assert response.metadata.status.code ==
               :FAILED_PRECONDITION

      assert response.metadata.status.message ==
               "Repository host must be GitHub.com or Bitbucket.org"
    end

    test "returns a paginated project list filtered by owner" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      owner_id = Ecto.UUID.generate()
      org_id = Ecto.UUID.generate()

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id
        })

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id
        })

      {:ok, _project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project4} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id
        })

      {:ok, _non_org_project} = Support.Factories.Project.create()

      request =
        InternalApi.Projecthub.ListRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          pagination:
            InternalApi.Projecthub.PaginationRequest.new(
              page: 1,
              page_size: 2
            ),
          owner_id: owner_id
        )

      {:ok, response} = Stub.list(channel, request)

      assert response.metadata.status.code == :OK

      assert response.pagination ==
               InternalApi.Projecthub.PaginationResponse.new(
                 page_number: 1,
                 page_size: 2,
                 total_entries: 3,
                 total_pages: 2
               )

      assert Enum.count(response.projects) == 2
    end

    test "whrn there are no projects => returns an empty projects list" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.ListRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          pagination:
            InternalApi.Projecthub.PaginationRequest.new(
              page: 1,
              page_size: 2
            )
        )

      {:ok, response} = Stub.list(channel, request)

      assert response.metadata.status.code == :OK

      assert response.pagination ==
               InternalApi.Projecthub.PaginationResponse.new(
                 page_number: 1,
                 page_size: 2,
                 total_entries: 0,
                 total_pages: 1
               )

      assert Enum.empty?(response.projects)
    end
  end

  describe ".list_keyset" do
    test "returns a paginated project list" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "A"
        })

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "B"
        })

      {:ok, _project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "C"
        })

      {:ok, _project4} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "D"
        })

      {:ok, _non_org_project} = Support.Factories.Project.create()

      request =
        InternalApi.Projecthub.ListKeysetRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          page_token: "",
          page_size: 2
        )

      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK
      assert response.previous_page_token == ""

      # check if projects are sorted
      projects = Enum.map(response.projects, fn p -> p.metadata.name end)
      assert projects == ["A", "B"]

      # now fetch 2nd page
      request = %{request | page_token: response.next_page_token}
      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK
      assert response.next_page_token == ""

      # check if next page of projects is returned
      projects = Enum.map(response.projects, fn p -> p.metadata.name end)
      assert projects == ["C", "D"]
    end

    test "returns a paginated project list created after" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = "12345678-1234-5678-1234-010101010101"

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "A"
        })

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "B"
        })

      {:ok, project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "C"
        })

      {:ok, _project4} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          name: "D"
        })

      {:ok, _project5} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: "12345678-1234-5678-1234-567812345678",
          name: "E"
        })

      now = project3.created_at
      one_hour_ago = Timex.shift(now, hours: -1)
      one_minute_ago = Timex.shift(now, minutes: -1)
      {:ok, _} = Support.Factories.Project.move_in_time(project3, one_hour_ago)

      request =
        InternalApi.Projecthub.ListKeysetRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: "",
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          page_token: "",
          page_size: 2,
          created_after: Google.Protobuf.Timestamp.new(seconds: DateTime.to_unix(one_minute_ago))
        )

      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK
      assert response.previous_page_token == ""

      # check if projects are sorted
      projects = Enum.map(response.projects, fn p -> p.metadata.name end)
      assert projects == ["A", "B"]

      # now fetch 2nd page
      request = %{request | page_token: response.next_page_token}
      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK
      assert response.next_page_token == ""

      # check if next page of projects is returned
      projects = Enum.map(response.projects, fn p -> p.metadata.name end)
      assert projects == ["D", "E"]
    end

    test "returns a paginated project list filtered by repo url" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      url = "git@github.com:myorg/projecthub.git"
      org_id = Ecto.UUID.generate()

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(
          %{
            organization_id: org_id
          },
          %{
            url: url
          }
        )

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(
          %{
            organization_id: org_id
          },
          %{
            url: url
          }
        )

      {:ok, _project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project4} =
        Support.Factories.Project.create_with_repo(%{}, %{
          url: url
        })

      request =
        InternalApi.Projecthub.ListKeysetRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          page_cursor: "",
          page_size: 2,
          repo_url: "git://github.com/myorg/projecthub.git"
        )

      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK

      assert Enum.count(response.projects) == 2
    end

    test "returns precondition error when url is invalid" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      url = "git@foo.com:myorg/projecthub.git"
      org_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.ListKeysetRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          page_cursor: "",
          page_size: 2,
          repo_url: url
        )

      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code ==
               :FAILED_PRECONDITION

      assert response.metadata.status.message ==
               "Repository host must be GitHub.com or Bitbucket.org"
    end

    test "returns a paginated project list filtered by owner" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      owner_id = Ecto.UUID.generate()
      org_id = Ecto.UUID.generate()

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id
        })

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id
        })

      {:ok, _project3} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project4} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id
        })

      {:ok, _non_org_project} = Support.Factories.Project.create()

      request =
        InternalApi.Projecthub.ListKeysetRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          page_cursor: "",
          page_size: 2,
          owner_id: owner_id
        )

      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK

      assert Enum.count(response.projects) == 2
    end

    test "when there are projects in onboarding state => they are included" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      owner_id = Ecto.UUID.generate()
      org_id = Ecto.UUID.generate()

      {:ok, _project1} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id
        })

      {:ok, _project2} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id,
          creator_id: owner_id,
          state: Projecthub.Models.Project.StateMachine.onboarding()
        })

      {:ok, _non_org_project} = Support.Factories.Project.create()

      request =
        InternalApi.Projecthub.ListKeysetRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          page_cursor: "",
          page_size: 2,
          owner_id: owner_id
        )

      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK

      assert Enum.count(response.projects) == 2
      assert Enum.any?(response.projects, fn p -> p.status.state == :ONBOARDING end)
    end

    test "whrn there are no projects => returns an empty projects list" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.ListKeysetRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          page_cursor: "",
          page_size: 2
        )

      {:ok, response} = Stub.list_keyset(channel, request)

      assert response.metadata.status.code == :OK

      assert response.next_page_token == ""

      assert Enum.empty?(response.projects)
    end
  end

  describe ".finish_onboarding" do
    test "when the project is in onboarding state => finishes the onboarding" do
      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{state: Projecthub.Models.Project.StateMachine.onboarding()})

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.FinishOnboardingRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id
        )

      {:ok, response} = Stub.finish_onboarding(channel, request)

      assert response.metadata.status.code == :OK

      {:ok, project} = Projecthub.Models.Project.find(project.id)
      assert project.state == Projecthub.Models.Project.StateMachine.ready()
    end

    test "when the project is in ready state => noop and ok response" do
      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{state: Projecthub.Models.Project.StateMachine.ready()})

      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        InternalApi.Projecthub.FinishOnboardingRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id
        )

      {:ok, response} = Stub.finish_onboarding(channel, request)

      assert response.metadata.status.code == :OK

      {:ok, project} = Projecthub.Models.Project.find(project.id)
      assert project.state == Projecthub.Models.Project.StateMachine.ready()
    end
  end

  describe ".change_project_owner" do
    # TODO
  end

  describe ".regenerate_deploy_key" do
    # TODO
  end

  describe ".check_deploy_key" do
    # TODO
  end

  describe ".check_webhook" do
    # TODO
  end

  describe ".regenerate_webhook" do
    # TODO
  end

  describe ".create" do
    def create_request(name: name, org_id: org_id, request_id: request_id) do
      InternalApi.Projecthub.CreateRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(
            api_version: "",
            kind: "",
            req_id: request_id,
            org_id: org_id,
            user_id: "12345678-1234-5678-1234-567812345678"
          ),
        project:
          InternalApi.Projecthub.Project.new(
            metadata:
              InternalApi.Projecthub.Project.Metadata.new(
                name: name,
                id: "12345678-1234-5678-1234-567812345678",
                owner_id: "12345678-1234-5678-1234-567812345678",
                org_id: org_id,
                description: "A repo for testing SemaphoreCI features"
              ),
            spec:
              InternalApi.Projecthub.Project.Spec.new(
                repository:
                  InternalApi.Projecthub.Project.Spec.Repository.new(
                    url: "repo_url",
                    name: "repo_name",
                    owner: "repo_owner"
                  )
              )
          )
      )
    end

    def create_request_with_invalid_sem_approve_options(org_id: org_id, request_id: request_id) do
      InternalApi.Projecthub.CreateRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(
            api_version: "",
            kind: "",
            req_id: request_id,
            org_id: org_id,
            user_id: "12345678-1234-5678-1234-567812345678"
          ),
        project:
          InternalApi.Projecthub.Project.new(
            metadata:
              InternalApi.Projecthub.Project.Metadata.new(
                name: "organization",
                id: "12345678-1234-5678-1234-567812345678",
                owner_id: "12345678-1234-5678-1234-567812345678",
                org_id: org_id,
                description: "A repo for testing SemaphoreCI features"
              ),
            spec:
              InternalApi.Projecthub.Project.Spec.new(
                repository:
                  InternalApi.Projecthub.Project.Spec.Repository.new(
                    url: "repo_url",
                    name: "repo_name",
                    owner: "repo_owner",
                    run_on: [:PULL_REQUESTS],
                    forked_pull_requests:
                      InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                        allowed_contributors: [],
                        allow_sem_approve_include_secrets: true,
                        allow_sem_approve_enable_cache: true
                      )
                  )
              )
          )
      )
    end

    test "when there are errors with the repo => returns a failed precondition, project is removed" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      request =
        create_request(
          name: "organization",
          org_id: Ecto.UUID.generate(),
          request_id: Ecto.UUID.generate()
        )

      with_mock Projecthub.Models.Repository, [:passthrough], create: fn _ -> {:error, "Some error"} end do
        {:ok, response} = Stub.create(channel, request)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: :FAILED_PRECONDITION,
                   message: "Some error"
                 )

        assert Repo.aggregate(Project, :count, :id) == 0
      end
    end

    test "when the org already has a project with the same name => returns a failed precondition" do
      org_id = Ecto.UUID.generate()

      {:ok, _project} =
        Support.Factories.Project.create(%{
          organization_id: org_id,
          name: "some_project"
        })

      request = create_request(name: "some_project", org_id: org_id, request_id: Ecto.UUID.generate())

      assert Repo.aggregate(Project, :count, :id) == 1

      response = GrpcServer.create(request, nil)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION),
                 message: "Project name 'some_project' is already taken"
               )

      assert Repo.aggregate(Project, :count, :id) == 1
    end

    test "when the org hits the quota limit for number of projects => returns a failed precondition" do
      org_id = Ecto.UUID.generate()

      Enum.each(1..8, fn _ ->
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })
      end)

      {:ok, project} = Support.Factories.Project.create_with_repo(%{organization_id: org_id})

      request1 =
        create_request(
          name: "some_other_project",
          org_id: org_id,
          request_id: Ecto.UUID.generate()
        )

      request2 =
        create_request(
          name: "some_other_project_2",
          org_id: org_id,
          request_id: Ecto.UUID.generate()
        )

      with_mocks([
        {Project, [:passthrough], [create: fn _a, _u, _o, _p, _r, _i, _s -> {:ok, project} end]}
      ]) do
        assert Repo.aggregate(Project, :count, :id) == 9

        response = GrpcServer.create(request1, nil)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                   message: ""
                 )

        {:ok, _project} = Support.Factories.Project.create_with_repo(%{organization_id: org_id})
        response = GrpcServer.create(request2, nil)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION),
                   message:
                     "The organization has reached a maximum number of projects. To increase the quota, please contact support"
                 )

        assert Repo.aggregate(Project, :count, :id) == 10
      end
    end

    test "when the org is open source => creates public project" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      org_response =
        InternalApi.Organization.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          organization:
            InternalApi.Organization.Organization.new(
              org_username: "organization",
              org_id: org_id,
              open_source: true
            )
        )

      FunRegistry.set!(Support.FakeServices.OrganizationService, :describe, org_response)
      FunRegistry.set!(Support.FakeServices.FeatureService, :organization_features, org_response)

      request =
        InternalApi.Projecthub.CreateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata:
                InternalApi.Projecthub.Project.Metadata.new(
                  name: "organization",
                  id: "12345678-1234-5678-1234-567812345678",
                  owner_id: "12345678-1234-5678-1234-567812345678",
                  org_id: org_id,
                  description: "A repo for testing SemaphoreCI features"
                ),
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "repo_url",
                      name: "repo_name",
                      owner: "repo_owner"
                    ),
                  visibility: :PRIVATE
                )
            )
        )

      {:ok, response} = Stub.create(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project.spec.visibility == :PUBLIC
    end

    test "when everything is in order with request => creates the project and returns ok" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      org_response =
        InternalApi.Organization.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          organization:
            InternalApi.Organization.Organization.new(
              org_username: "organization",
              org_id: org_id
            )
        )

      FunRegistry.set!(Support.FakeServices.OrganizationService, :describe, org_response)

      FunRegistry.set!(Support.FakeServices.FeatureService, :organization_features, org_response)

      request =
        InternalApi.Projecthub.CreateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata:
                InternalApi.Projecthub.Project.Metadata.new(
                  name: "organization",
                  id: "12345678-1234-5678-1234-567812345678",
                  owner_id: "12345678-1234-5678-1234-567812345678",
                  org_id: org_id,
                  description: "A repo for testing SemaphoreCI features"
                ),
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "repo_url",
                      name: "repo_name",
                      owner: "repo_owner"
                    )
                )
            )
        )

      {:ok, response} = Stub.create(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project
      {:ok, project} = Projecthub.Models.Project.find(response.project.metadata.id)
      assert project.state == Projecthub.Models.Project.StateMachine.initializing_skip()
    end

    test "when creating fails with specific error message => returns the error message" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      org_response =
        InternalApi.Organization.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          organization:
            InternalApi.Organization.Organization.new(
              org_username: "organization",
              org_id: org_id
            )
        )

      FunRegistry.set!(Support.FakeServices.OrganizationService, :describe, org_response)

      request =
        InternalApi.Projecthub.CreateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata:
                InternalApi.Projecthub.Project.Metadata.new(
                  name: "organization",
                  id: "12345678-1234-5678-1234-567812345678",
                  owner_id: "12345678-1234-5678-1234-567812345678",
                  org_id: org_id,
                  description: "A repo for testing SemaphoreCI features"
                ),
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "repo_url",
                      name: "repo_name",
                      owner: "repo_owner"
                    ),
                  public: true
                )
            )
        )

      {:ok, project} = Support.Factories.Project.create()

      {:ok, _} =
        Support.Factories.Repository.create(%{
          project_id: project.id
        })

      with_mocks([
        {Project, [:passthrough], [create: fn _a, _u, _o, _p, _r, _i, _s -> {:error, "Custom error message"} end]}
      ]) do
        {:ok, response} = Stub.create(channel, request)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: :FAILED_PRECONDITION,
                   message: "Custom error message"
                 )
      end
    end

    test "when project with the same request_id already exists => returns that project" do
      request_id = Ecto.UUID.generate()

      request = create_request(name: "organization", org_id: Ecto.UUID.generate(), request_id: request_id)

      {:ok, _project} = Support.Factories.Project.create_with_repo(%{request_id: request_id})

      response = GrpcServer.create(request, nil)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                 message: ""
               )

      assert response.project
    end

    test "when the new_project_onboarding is enabled, skip_onboarding is false, initial project state is initializing" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      org_response =
        InternalApi.Organization.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          organization:
            InternalApi.Organization.Organization.new(
              org_username: "organization",
              org_id: org_id
            )
        )

      FunRegistry.set!(Support.FakeServices.OrganizationService, :describe, org_response)

      FunRegistry.set!(Support.FakeServices.FeatureService, :organization_features, org_response)

      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        availability = InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 10)

        InternalApi.Feature.ListOrganizationFeaturesResponse.new(
          organization_features: [
            [feature: %{type: "max_projects_in_org"}, availability: availability],
            [feature: %{type: "new_project_onboarding"}, availability: availability]
          ]
        )
      end)

      request = create_request(name: "organization", org_id: org_id, request_id: Ecto.UUID.generate())

      {:ok, response} = Stub.create(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      {:ok, project} = Projecthub.Models.Project.find(response.project.metadata.id)
      assert project.state == Projecthub.Models.Project.StateMachine.initializing()
    end

    test "returns failed precondition when sem-approve options are invalid" do
      request =
        create_request_with_invalid_sem_approve_options(
          org_id: Ecto.UUID.generate(),
          request_id: Ecto.UUID.generate()
        )

      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        InternalApi.Feature.ListOrganizationFeaturesResponse.new(
          organization_features: [
            [
              feature: %{type: "sem_approve_options"},
              availability: InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 1)
            ]
          ]
        )
      end)

      response = GrpcServer.create(request, nil)

      assert response.metadata.status.code ==
               InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION)

      assert response.metadata.status.message =~
               "Sem-approve options require forked pull requests to be enabled"

      assert response.metadata.status.message =~
               "Sem-approve options require at least one trusted contributor"
    end
  end

  describe ".create github_app owner validation" do
    def integration_create_request(org_id, url, integration_type) do
      InternalApi.Projecthub.CreateRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(
            api_version: "",
            kind: "",
            req_id: "",
            org_id: org_id,
            user_id: "12345678-1234-5678-1234-567812345678"
          ),
        project:
          InternalApi.Projecthub.Project.new(
            metadata:
              InternalApi.Projecthub.Project.Metadata.new(
                name: "new_project",
                id: "12345678-1234-5678-1234-567812345678",
                owner_id: "12345678-1234-5678-1234-567812345678",
                org_id: org_id,
                description: "A repo for testing SemaphoreCI features"
              ),
            spec:
              InternalApi.Projecthub.Project.Spec.new(
                repository:
                  InternalApi.Projecthub.Project.Spec.Repository.new(
                    url: url,
                    name: "new_repo",
                    owner: "",
                    integration_type: integration_type
                  )
              )
          )
      )
    end

    def stub_service_account_user do
      response =
        InternalApi.User.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          user_id: Ecto.UUID.generate(),
          name: "automation",
          github_token: Support.FakeServices.github_token(),
          user: InternalApi.User.User.new(creation_source: :SERVICE_ACCOUNT)
        )

      FunRegistry.set!(Support.FakeServices.UserService, :describe, response)
    end

    test "succeeds when the organization already has a github_app project for the owner" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      {:ok, _existing} =
        Support.Factories.Project.create_with_repo(
          %{organization_id: org_id, name: "existing_project"},
          %{owner: "acme", integration_type: "github_app"}
        )

      request = integration_create_request(org_id, "https://github.com/acme/another-repo", :GITHUB_APP)

      response = GrpcServer.create(request, nil)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                 message: ""
               )
    end

    test "is rejected when the organization has no project for the owner" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      request = integration_create_request(org_id, "https://github.com/acme/another-repo", :GITHUB_APP)

      response = GrpcServer.create(request, nil)

      assert response.metadata.status.code ==
               InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION)

      assert response.metadata.status.message =~ "owned by acme"
      assert Repo.aggregate(Project, :count, :id) == 0
    end

    test "is rejected when the organization only has a project for a different owner" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      {:ok, _existing} =
        Support.Factories.Project.create_with_repo(
          %{organization_id: org_id, name: "existing_project"},
          %{owner: "globex", integration_type: "github_app"}
        )

      request = integration_create_request(org_id, "https://github.com/acme/another-repo", :GITHUB_APP)

      response = GrpcServer.create(request, nil)

      assert response.metadata.status.code ==
               InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION)

      assert response.metadata.status.message =~ "owned by acme"
    end

    test "allows a regular user to create the first project for a new owner" do
      org_id = Ecto.UUID.generate()

      request = integration_create_request(org_id, "https://github.com/acme/another-repo", :GITHUB_APP)

      response = GrpcServer.create(request, nil)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                 message: ""
               )
    end

    test "does not apply the check to a github_oauth_token project" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      request = integration_create_request(org_id, "https://github.com/acme/another-repo", :GITHUB_OAUTH_TOKEN)

      response = GrpcServer.create(request, nil)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                 message: ""
               )
    end

    test "matches the owner case-insensitively" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      {:ok, _existing} =
        Support.Factories.Project.create_with_repo(
          %{organization_id: org_id, name: "existing_project"},
          %{owner: "Foo", integration_type: "github_app"}
        )

      request = integration_create_request(org_id, "https://github.com/foo/bar", :GITHUB_APP)

      response = GrpcServer.create(request, nil)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                 message: ""
               )
    end
  end

  describe ".fork_and_create github_app owner validation" do
    def fork_request(org_id, url, integration_type) do
      InternalApi.Projecthub.ForkAndCreateRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(
            api_version: "",
            kind: "",
            req_id: "",
            org_id: org_id,
            user_id: "12345678-1234-5678-1234-567812345678"
          ),
        project:
          InternalApi.Projecthub.Project.new(
            metadata:
              InternalApi.Projecthub.Project.Metadata.new(
                name: "forked_project",
                id: "12345678-1234-5678-1234-567812345678",
                owner_id: "12345678-1234-5678-1234-567812345678",
                org_id: org_id,
                description: "A repo for testing SemaphoreCI features"
              ),
            spec:
              InternalApi.Projecthub.Project.Spec.new(
                repository:
                  InternalApi.Projecthub.Project.Spec.Repository.new(
                    url: url,
                    name: "forked_repo",
                    owner: "",
                    integration_type: integration_type
                  )
              )
          )
      )
    end

    def forked_repo_response do
      InternalApi.Repository.ForkResponse.new(
        remote_repository: InternalApi.Repository.RemoteRepository.new(url: "https://github.com/acme/forked-repo")
      )
    end

    test "succeeds when the organization already has a github_app project for the source owner" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      {:ok, _existing} =
        Support.Factories.Project.create_with_repo(
          %{organization_id: org_id, name: "existing_project"},
          %{owner: "acme", integration_type: "github_app"}
        )

      request = fork_request(org_id, "https://github.com/acme/source-repo", :GITHUB_APP)

      with_mock Projecthub.RepositoryHubClient, [:passthrough], fork: fn _ -> {:ok, forked_repo_response()} end do
        response = GrpcServer.fork_and_create(request, nil)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                   message: ""
                 )
      end
    end

    test "is rejected when the organization has no project for the source owner" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      request = fork_request(org_id, "https://github.com/acme/source-repo", :GITHUB_APP)

      response = GrpcServer.fork_and_create(request, nil)

      assert response.metadata.status.code ==
               InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION)

      assert response.metadata.status.message =~ "owned by acme"
      assert Repo.aggregate(Project, :count, :id) == 0
    end

    test "allows a regular user to fork for a new owner" do
      org_id = Ecto.UUID.generate()

      request = fork_request(org_id, "https://github.com/acme/source-repo", :GITHUB_APP)

      with_mock Projecthub.RepositoryHubClient, [:passthrough], fork: fn _ -> {:ok, forked_repo_response()} end do
        response = GrpcServer.fork_and_create(request, nil)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                   message: ""
                 )
      end
    end

    test "does not apply the check to a github_oauth_token fork" do
      org_id = Ecto.UUID.generate()
      stub_service_account_user()

      request = fork_request(org_id, "https://github.com/acme/source-repo", :GITHUB_OAUTH_TOKEN)

      with_mock Projecthub.RepositoryHubClient, [:passthrough], fork: fn _ -> {:ok, forked_repo_response()} end do
        response = GrpcServer.fork_and_create(request, nil)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: InternalApi.Projecthub.ResponseMeta.Code.value(:OK),
                   message: ""
                 )
      end
    end
  end

  describe "generic git feature check" do
    @git_url "ssh://git@git.example.com/acme/repo.git"

    test ".create is rejected when the git feature is disabled" do
      set_git_feature(:HIDDEN)

      response = GrpcServer.create(integration_create_request(Ecto.UUID.generate(), @git_url, :GIT), nil)

      assert_git_not_enabled(response)
    end

    test ".create is rejected when the organization has no git feature" do
      set_git_feature(nil)

      response = GrpcServer.create(integration_create_request(Ecto.UUID.generate(), @git_url, :GIT), nil)

      assert_git_not_enabled(response)
    end

    test ".create is rejected when the features can't be fetched" do
      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        raise GRPC.RPCError, status: :unavailable, message: "unavailable"
      end)

      response = GrpcServer.create(integration_create_request(Ecto.UUID.generate(), @git_url, :GIT), nil)

      assert_git_not_enabled(response)
    end

    test ".create succeeds when the git feature is enabled" do
      set_git_feature(:ENABLED)

      response = GrpcServer.create(integration_create_request(Ecto.UUID.generate(), @git_url, :GIT), nil)

      assert response.metadata.status.code == InternalApi.Projecthub.ResponseMeta.Code.value(:OK)
      assert Repo.aggregate(Project, :count, :id) == 1
    end

    test ".create of other integration types doesn't need the git feature" do
      set_git_feature(:HIDDEN)

      response =
        GrpcServer.create(
          integration_create_request(Ecto.UUID.generate(), "https://github.com/acme/repo", :GITHUB_APP),
          nil
        )

      assert response.metadata.status.code == InternalApi.Projecthub.ResponseMeta.Code.value(:OK)
    end

    test ".fork_and_create is rejected before forking when the git feature is disabled" do
      set_git_feature(:HIDDEN)

      with_mock Projecthub.RepositoryHubClient, [:passthrough], fork: fn _ -> {:ok, forked_repo_response()} end do
        response = GrpcServer.fork_and_create(fork_request(Ecto.UUID.generate(), @git_url, :GIT), nil)

        assert_git_not_enabled(response)
        refute called(Projecthub.RepositoryHubClient.fork(:_))
      end
    end

    test ".update can't turn a GitHub project into a generic git project" do
      {:ok, project} = Support.Factories.Project.create_with_repo()
      refute project.repository.integration_type == :GIT
      test_pid = self()

      update = fn params ->
        send(test_pid, {:repository_update, params})
        {:error, %{message: "stop here"}}
      end

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          omit_schedulers_and_tasks: true,
          project:
            InternalApi.Projecthub.Project.new(
              metadata: InternalApi.Projecthub.Project.Metadata.new(id: project.id, name: project.name),
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository: InternalApi.Projecthub.Project.Spec.Repository.new(url: @git_url, integration_type: :GIT)
                )
            )
        )

      with_mock Projecthub.RepositoryHubClient, [:passthrough], update: update do
        GrpcServer.update(request, nil)
      end

      assert_received {:repository_update, params}
      assert params.integration_type == project.repository.integration_type
    end

    defp assert_git_not_enabled(response) do
      assert response.metadata.status.code ==
               InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION)

      assert response.metadata.status.message == "Generic Git projects are not enabled for this organization."
      assert Repo.aggregate(Project, :count, :id) == 0
    end

    defp set_git_feature(state) do
      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        enabled = InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 10)

        git =
          if state do
            [
              [
                feature: %{type: "git"},
                availability: InternalApi.Feature.Availability.new(state: state, quantity: 1)
              ]
            ]
          else
            []
          end

        InternalApi.Feature.ListOrganizationFeaturesResponse.new(
          organization_features: [[feature: %{type: "max_projects_in_org"}, availability: enabled] | git]
        )
      end)
    end
  end

  describe ".update" do
    test "returns FAILED_PRECONDITION when the stored task settings cannot be read" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      {:ok, project} = Support.Factories.Project.create_with_repo()

      FunRegistry.set!(Support.FakeServices.PeriodicSchedulerService, :list, fn _req, _stream ->
        InternalApi.PeriodicScheduler.ListResponse.new(
          status: InternalApi.Status.new(code: :INTERNAL, message: "scheduler down")
        )
      end)

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata:
                InternalApi.Projecthub.Project.Metadata.new(
                  name: project.name,
                  id: project.id,
                  org_id: project.organization_id
                ),
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "git@github.com:myorg/hello-world.git",
                      pipeline_file: ".semaphore/semaphore.yml",
                      connected: true
                    ),
                  schedulers: [
                    InternalApi.Projecthub.Project.Spec.Scheduler.new(
                      id: "12345678-1234-5678-1234-567812345678",
                      name: "cron",
                      branch: "master",
                      at: "* * * * *",
                      pipeline_file: ".semaphore/cron.yml"
                    )
                  ],
                  visibility: :PRIVATE
                )
            )
        )

      # the abort must surface as a precondition failure with a real message,
      # not crash the response encoder on its way out
      assert {:ok, response} = Stub.update(channel, request)
      assert response.metadata.status.code == :FAILED_PRECONDITION
      assert response.metadata.status.message =~ "commit status settings"
    end

    test "updates the project and returns it" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      {:ok, project} = Support.Factories.Project.create_with_repo()

      project_params =
        InternalApi.Projecthub.Project.Metadata.new(
          name: "organization",
          id: project.id,
          owner_id: project.creator_id,
          org_id: project.organization_id,
          description: "A repo for testing SemaphoreCI features"
        )

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata: project_params,
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "git@github.com:myorg/hello-world.git",
                      forked_pull_requests:
                        InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                          allowed_secrets: ["aws-secret"]
                        ),
                      run_on: [:BRANCHES, :PULL_REQUESTS],
                      owner: "",
                      pipeline_file: ".semaphore/b.yml",
                      status:
                        InternalApi.Projecthub.Project.Spec.Repository.Status.new(
                          pipeline_files: [
                            InternalApi.Projecthub.Project.Spec.Repository.Status.PipelineFile.new(
                              path: ".semaphore/b.yml",
                              level: :BLOCK
                            )
                          ]
                        ),
                      whitelist:
                        InternalApi.Projecthub.Project.Spec.Repository.Whitelist.new(
                          branches: ["master", "/feature-*/"],
                          tags: []
                        ),
                      connected: true
                    ),
                  schedulers: [],
                  visibility: :PUBLIC,
                  custom_permissions: false,
                  debug_permissions: [:DEFAULT_BRANCH],
                  attach_permissions: []
                )
            )
        )

      response =
        with_mock Projecthub.RepositoryHubClient, [:passthrough], [] do
          {:ok, response} = Stub.update(channel, request)

          [update_request] =
            for {_pid, {Projecthub.RepositoryHubClient, :update, [params | _]}, _result} <-
                  :meck.history(Projecthub.RepositoryHubClient),
                do: params

          assert update_request.user_id == "12345678-1234-5678-1234-567812345678"

          response
        end

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project.metadata.name == "organization"
      assert response.project.metadata.id == project.id
      assert response.project.metadata.owner_id == project.creator_id
      assert response.project.metadata.org_id == project.organization_id
      assert response.project.metadata.description == "A repo for testing SemaphoreCI features"
      assert response.project.spec.public == true

      assert response.project.spec.visibility == :PUBLIC

      assert response.project.spec.custom_permissions == false
      assert response.project.spec.debug_permissions == []

      assert response.project.spec.attach_permissions == []
    end

    test "when allowed_secrets are ommited => set default empty value" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      {:ok, project} = Support.Factories.Project.create_with_repo()

      project_metadata =
        InternalApi.Projecthub.Project.Metadata.new(
          name: "organization",
          id: project.id,
          owner_id: project.creator_id,
          org_id: project.organization_id,
          description: "A repo for testing SemaphoreCI features"
        )

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata: project_metadata,
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(url: "git@github.com:myorg/hello-world.git"),
                  schedulers: []
                )
            )
        )

      with_mock Projecthub.Models.Repository, [:passthrough], update: fn repository, _params -> {:ok, repository} end do
        {:ok, response} = Stub.update(channel, request)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

        assert response.project.spec.public == false
        assert_called(Projecthub.Models.Repository.update(project.repository, %{}))
      end
    end

    test "updates project with sem-approve options when forked PR prerequisites are met" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      {:ok, project} = Support.Factories.Project.create_with_repo()

      project_metadata =
        InternalApi.Projecthub.Project.Metadata.new(
          name: "organization",
          id: project.id,
          owner_id: project.creator_id,
          org_id: project.organization_id,
          description: "A repo for testing SemaphoreCI features"
        )

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata: project_metadata,
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "git@github.com:myorg/hello-world.git",
                      run_on: [:BRANCHES, :FORKED_PULL_REQUESTS],
                      forked_pull_requests:
                        InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                          allowed_contributors: ["trusted-user"],
                          allow_sem_approve_include_secrets: true,
                          allow_sem_approve_enable_cache: true
                        )
                    ),
                  schedulers: []
                )
            )
        )

      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        InternalApi.Feature.ListOrganizationFeaturesResponse.new(
          organization_features: [
            [
              feature: %{type: "sem_approve_options"},
              availability: InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 1)
            ]
          ]
        )
      end)

      {:ok, response} = Stub.update(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

      assert response.project.spec.repository.forked_pull_requests.allow_sem_approve_include_secrets == true
      assert response.project.spec.repository.forked_pull_requests.allow_sem_approve_enable_cache == true
      assert response.project.spec.repository.forked_pull_requests.allowed_contributors == ["trusted-user"]
    end

    test "does not wipe stored sem-approve options when the feature is disabled during an update" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      # Configure the options directly (as if set while the feature was
      # enabled) without going through the API, so the org's feature cache is
      # not warmed to "enabled".
      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          allow_sem_approve_include_secrets: true,
          allow_sem_approve_enable_cache: true
        })

      project_metadata =
        InternalApi.Projecthub.Project.Metadata.new(
          name: "organization",
          id: project.id,
          owner_id: project.creator_id,
          org_id: project.organization_id,
          description: "A repo for testing SemaphoreCI features"
        )

      build_request = fn include_secrets, enable_cache ->
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata: project_metadata,
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "git@github.com:myorg/hello-world.git",
                      run_on: [:BRANCHES, :FORKED_PULL_REQUESTS],
                      forked_pull_requests:
                        InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                          allowed_contributors: ["trusted-user"],
                          allow_sem_approve_include_secrets: include_secrets,
                          allow_sem_approve_enable_cache: enable_cache
                        )
                    ),
                  schedulers: []
                )
            )
        )
      end

      # Feature DISABLED (deliberate rollback or a transient feature-service
      # failure). The org's feature cache is cold, so this is what the update
      # observes.
      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        InternalApi.Feature.ListOrganizationFeaturesResponse.new(organization_features: [])
      end)

      # An ordinary update that carries the options as false. With the feature
      # disabled the stored (true) values must be preserved, not overwritten.
      {:ok, response} = Stub.update(channel, build_request.(false, false))
      assert response.metadata.status.code == :OK

      {:ok, preserved} = Projecthub.Models.Project.find(project.id)
      assert preserved.allow_sem_approve_include_secrets == true
      assert preserved.allow_sem_approve_enable_cache == true
    end

    for {label, run_on, contributors} <- [
          {"forked pull requests are disabled", [:BRANCHES], ["trusted-user"]},
          {"trusted contributors are removed", [:BRANCHES, :FORKED_PULL_REQUESTS], []}
        ] do
      test "clears stored sem-approve options when #{label} while the feature is disabled" do
        {:ok, channel} =
          GRPC.Stub.connect("localhost:50051",
            interceptors: [
              Projecthub.Util.GRPC.ClientRequestIdInterceptor,
              Projecthub.Util.GRPC.ClientLoggerInterceptor,
              Projecthub.Util.GRPC.ClientRunAsyncInterceptor
            ]
          )

        {:ok, project} =
          Support.Factories.Project.create_with_repo(%{
            allow_sem_approve_include_secrets: true,
            allow_sem_approve_enable_cache: true
          })

        request =
          InternalApi.Projecthub.UpdateRequest.new(
            metadata:
              InternalApi.Projecthub.RequestMeta.new(
                org_id: project.organization_id,
                user_id: "12345678-1234-5678-1234-567812345678"
              ),
            project:
              InternalApi.Projecthub.Project.new(
                metadata:
                  InternalApi.Projecthub.Project.Metadata.new(
                    name: "organization",
                    id: project.id,
                    owner_id: project.creator_id,
                    org_id: project.organization_id,
                    description: "A repo for testing SemaphoreCI features"
                  ),
                spec:
                  InternalApi.Projecthub.Project.Spec.new(
                    repository:
                      InternalApi.Projecthub.Project.Spec.Repository.new(
                        url: "git@github.com:myorg/hello-world.git",
                        run_on: unquote(run_on),
                        forked_pull_requests:
                          InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                            allowed_contributors: unquote(contributors),
                            allow_sem_approve_include_secrets: true,
                            allow_sem_approve_enable_cache: true
                          )
                      ),
                    schedulers: []
                  )
              )
          )

        FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
          InternalApi.Feature.ListOrganizationFeaturesResponse.new(organization_features: [])
        end)

        {:ok, response} = Stub.update(channel, request)
        assert response.metadata.status.code == :OK

        {:ok, cleared} = Projecthub.Models.Project.find(project.id)
        assert cleared.allow_sem_approve_include_secrets == false
        assert cleared.allow_sem_approve_enable_cache == false
      end
    end

    test "when the project can't be found => returns not found" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      project_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: "12345678-1234-5678-1234-567812345678",
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata:
                InternalApi.Projecthub.Project.Metadata.new(
                  name: "organization",
                  id: project_id,
                  owner_id: "12345678-1234-5678-1234-567812345678",
                  org_id: "12345678-1234-5678-1234-567812345678",
                  description: "A repo for testing SemaphoreCI features"
                ),
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "repo_url",
                      name: "repo_name",
                      owner: "repo_owner"
                    )
                )
            )
        )

      {:ok, response} = Stub.update(channel, request)

      assert response.metadata.status ==
               InternalApi.Projecthub.ResponseMeta.Status.new(
                 code: :NOT_FOUND,
                 message: "project #{project_id} not found"
               )
    end

    test "when the project update fails because of invalid params => returns an error response" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      {:ok, project} = Support.Factories.Project.create()

      project_metadata =
        InternalApi.Projecthub.Project.Metadata.new(
          name: "organization",
          id: project.id,
          owner_id: project.creator_id,
          org_id: project.organization_id,
          description: "A repo for testing SemaphoreCI features"
        )

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata: project_metadata,
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "repo_url",
                      name: "repo_name",
                      owner: "repo_owner",
                      run_on: [:PULL_REQUESTS]
                    ),
                  schedulers: []
                )
            )
        )

      _project_params = %{
        allowed_secrets: "",
        allow_sem_approve_enable_cache: false,
        allow_sem_approve_include_secrets: false,
        build_branch: false,
        build_forked_pr: false,
        build_pr: true,
        build_tag: false,
        description: project_metadata.description,
        name: project_metadata.name
      }

      with_mock ParamsChecker, run: fn _spec, _os, _feature -> {:error, ["message1", "message2"]} end do
        {:ok, response} = Stub.update(channel, request)

        assert_called(ParamsChecker.run(request.project.spec, false, :_))

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: :FAILED_PRECONDITION,
                   message: "message1, message2"
                 )
      end
    end

    test "when the project update fails for some reason => returns an error response" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      {:ok, project} = Support.Factories.Project.create()

      project_metadata =
        InternalApi.Projecthub.Project.Metadata.new(
          name: "organization",
          id: project.id,
          owner_id: project.creator_id,
          org_id: project.organization_id,
          description: "A repo for testing SemaphoreCI features"
        )

      request =
        InternalApi.Projecthub.UpdateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata: project_metadata,
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "repo_url",
                      name: "repo_name",
                      owner: "repo_owner",
                      run_on: [
                        InternalApi.Projecthub.Project.Spec.Repository.RunType.value(:PULL_REQUESTS)
                      ]
                    ),
                  schedulers: []
                )
            )
        )

      project_params = %{
        allowed_secrets: "",
        allow_sem_approve_enable_cache: false,
        allow_sem_approve_include_secrets: false,
        build_branch: false,
        build_forked_pr: false,
        build_pr: true,
        build_tag: false,
        description: project_metadata.description,
        name: project_metadata.name
      }

      with_mock Project, [:passthrough], update: fn _p, _pp, _r, _s, _t, _req, _omit -> {:error, ["oops"]} end do
        {:ok, response} = Stub.update(channel, request)

        repo_params = %{
          url: request.project.spec.repository.url,
          name: request.project.spec.repository.name,
          owner: request.project.spec.repository.owner
        }

        assert_called(
          Project.update(project, project_params, repo_params, [], [], "12345678-1234-5678-1234-567812345678", false)
        )

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(
                   code: :FAILED_PRECONDITION,
                   message: "oops"
                 )
      end
    end
  end

  describe "pull_request_commit" do
    alias InternalApi.Projecthub.Project.Spec.Repository

    @head_commit_error "Building pull requests on their head commit is supported only for GitHub projects"
    @head_builds_error "Building pull requests on their head commit is not available for this organization"

    setup do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      set_pr_head_builds(true)

      {:ok, channel: channel}
    end

    test "create without it => builds merge commits", %{channel: channel} do
      {:ok, response} = Stub.create(channel, pr_commit_create_request(Repository.new(url: "repo_url")))

      assert response.metadata.status.code == :OK
      assert response.project.spec.repository.pull_request_commit == :MERGE_COMMIT
      assert {:ok, %{pull_request_commit: "merge_commit"}} = Project.find(response.project.metadata.id)
    end

    test "create with HEAD_COMMIT on a GitHub project => builds head commits", %{channel: channel} do
      repository = Repository.new(url: "repo_url", integration_type: :GITHUB_APP, pull_request_commit: :HEAD_COMMIT)
      {:ok, response} = Stub.create(channel, pr_commit_create_request(repository))

      assert response.metadata.status.code == :OK
      assert response.project.spec.repository.pull_request_commit == :HEAD_COMMIT
      assert {:ok, %{pull_request_commit: "head_commit"}} = Project.find(response.project.metadata.id)
    end

    test "create with HEAD_COMMIT on a Bitbucket project => fails and creates nothing", %{channel: channel} do
      repository = Repository.new(url: "repo_url", integration_type: :BITBUCKET, pull_request_commit: :HEAD_COMMIT)
      request = pr_commit_create_request(repository)
      {:ok, response} = Stub.create(channel, request)

      assert response.metadata.status.code == :FAILED_PRECONDITION
      assert response.metadata.status.message == @head_commit_error

      assert {:error, :not_found} = Project.find_by_name(request.project.metadata.name, request.metadata.org_id)
    end

    test "update without it => keeps the stored value", %{channel: channel} do
      {:ok, project} = Support.Factories.Project.create_with_repo(%{pull_request_commit: "head_commit"})

      {:ok, response} = Stub.update(channel, pr_commit_update_request(project, Repository.new(url: "repo_url")))

      assert response.metadata.status.code == :OK
      assert response.project.spec.repository.pull_request_commit == :HEAD_COMMIT
      assert {:ok, %{pull_request_commit: "head_commit"}} = Project.find(project.id)
    end

    test "update with a value => stores it", %{channel: channel} do
      {:ok, project} = Support.Factories.Project.create_with_repo()

      head = Repository.new(url: "repo_url", pull_request_commit: :HEAD_COMMIT)
      {:ok, response} = Stub.update(channel, pr_commit_update_request(project, head))

      assert response.metadata.status.code == :OK
      assert response.project.spec.repository.pull_request_commit == :HEAD_COMMIT

      merge = Repository.new(url: "repo_url", pull_request_commit: :MERGE_COMMIT)
      {:ok, response} = Stub.update(channel, pr_commit_update_request(project, merge))

      assert response.metadata.status.code == :OK
      assert response.project.spec.repository.pull_request_commit == :MERGE_COMMIT
      assert {:ok, %{pull_request_commit: "merge_commit"}} = Project.find(project.id)
    end

    test "update with HEAD_COMMIT on a non-GitHub project => fails and keeps the stored value", %{
      channel: channel
    } do
      {:ok, project} = Support.Factories.Project.create_with_repo()
      bitbucket = %{project | repository: %{project.repository | integration_type: :BITBUCKET}}

      with_mock Project, [:passthrough], find_in_org: fn _org_id, _id -> {:ok, bitbucket} end do
        head = Repository.new(url: "repo_url", pull_request_commit: :HEAD_COMMIT)
        {:ok, response} = Stub.update(channel, pr_commit_update_request(project, head))

        assert response.metadata.status.code == :FAILED_PRECONDITION
        assert response.metadata.status.message == @head_commit_error

        merge = Repository.new(url: "repo_url", pull_request_commit: :MERGE_COMMIT)
        {:ok, response} = Stub.update(channel, pr_commit_update_request(project, merge))

        assert response.metadata.status.code == :OK
      end

      assert {:ok, %{pull_request_commit: "merge_commit"}} = Project.find(project.id)
    end

    test "create with HEAD_COMMIT while pr_head_builds is off => fails and creates nothing", %{channel: channel} do
      set_pr_head_builds(false)
      repository = Repository.new(url: "repo_url", integration_type: :GITHUB_APP, pull_request_commit: :HEAD_COMMIT)
      request = pr_commit_create_request(repository)
      {:ok, response} = Stub.create(channel, request)

      assert response.metadata.status.code == :FAILED_PRECONDITION
      assert response.metadata.status.message == @head_builds_error
      assert {:error, :not_found} = Project.find_by_name(request.project.metadata.name, request.metadata.org_id)
    end

    test "update to HEAD_COMMIT while pr_head_builds is off => fails and keeps the stored value", %{channel: channel} do
      set_pr_head_builds(false)
      {:ok, project} = Support.Factories.Project.create_with_repo()

      head = Repository.new(url: "repo_url", pull_request_commit: :HEAD_COMMIT)
      {:ok, response} = Stub.update(channel, pr_commit_update_request(project, head))

      assert response.metadata.status.code == :FAILED_PRECONDITION
      assert response.metadata.status.message == @head_builds_error
      assert {:ok, %{pull_request_commit: "merge_commit"}} = Project.find(project.id)
    end

    test "update keeping HEAD_COMMIT while pr_head_builds is off => succeeds", %{channel: channel} do
      set_pr_head_builds(false)
      {:ok, project} = Support.Factories.Project.create_with_repo(%{pull_request_commit: "head_commit"})

      head = Repository.new(url: "repo_url", pull_request_commit: :HEAD_COMMIT)
      {:ok, response} = Stub.update(channel, pr_commit_update_request(project, head))

      assert response.metadata.status.code == :OK
      assert {:ok, %{pull_request_commit: "head_commit"}} = Project.find(project.id)
    end

    test "update to MERGE_COMMIT while pr_head_builds is off => switches back", %{channel: channel} do
      set_pr_head_builds(false)
      {:ok, project} = Support.Factories.Project.create_with_repo(%{pull_request_commit: "head_commit"})

      merge = Repository.new(url: "repo_url", pull_request_commit: :MERGE_COMMIT)
      {:ok, response} = Stub.update(channel, pr_commit_update_request(project, merge))

      assert response.metadata.status.code == :OK
      assert response.project.spec.repository.pull_request_commit == :MERGE_COMMIT
      assert {:ok, %{pull_request_commit: "merge_commit"}} = Project.find(project.id)
    end

    defp set_pr_head_builds(enabled) do
      availability = InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 10)

      features =
        if enabled do
          [
            [feature: %{type: "max_projects_in_org"}, availability: availability],
            [feature: %{type: "pr_head_builds"}, availability: availability]
          ]
        else
          [[feature: %{type: "max_projects_in_org"}, availability: availability]]
        end

      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        InternalApi.Feature.ListOrganizationFeaturesResponse.new(organization_features: features)
      end)
    end

    defp pr_commit_create_request(repository) do
      org_id = Ecto.UUID.generate()

      org_response =
        InternalApi.Organization.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          organization: InternalApi.Organization.Organization.new(org_username: "organization", org_id: org_id)
        )

      FunRegistry.set!(Support.FakeServices.OrganizationService, :describe, org_response)

      InternalApi.Projecthub.CreateRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(org_id: org_id, user_id: "12345678-1234-5678-1234-567812345678"),
        project:
          InternalApi.Projecthub.Project.new(
            metadata: InternalApi.Projecthub.Project.Metadata.new(name: "pr-commit-project"),
            spec: InternalApi.Projecthub.Project.Spec.new(repository: repository)
          )
      )
    end

    defp pr_commit_update_request(project, repository) do
      InternalApi.Projecthub.UpdateRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(
            org_id: project.organization_id,
            user_id: "12345678-1234-5678-1234-567812345678"
          ),
        project:
          InternalApi.Projecthub.Project.new(
            metadata:
              InternalApi.Projecthub.Project.Metadata.new(
                name: project.name,
                id: project.id,
                org_id: project.organization_id
              ),
            spec: InternalApi.Projecthub.Project.Spec.new(repository: repository, schedulers: [])
          ),
        omit_schedulers_and_tasks: true
      )
    end
  end

  describe ".destroy" do
    test "destroys the project" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      request =
        InternalApi.Projecthub.DestroyRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id,
          name: ""
        )

      with_mock Project, [:passthrough], soft_destroy: fn _p, _u -> {:ok, nil} end do
        {:ok, response} = Stub.destroy(channel, request)

        assert_called(Project.soft_destroy(:_, :_))

        assert response.metadata.status.code ==
                 :OK
      end
    end

    test "when the request has the project name => destroys the project" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _project_with_same_name} =
        Support.Factories.Project.create_with_repo(%{
          name: project.name
        })

      request =
        InternalApi.Projecthub.DestroyRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: "",
          name: project.name
        )

      with_mock Project, [:passthrough], soft_destroy: fn _p, _u -> {:ok, nil} end do
        {:ok, response} = Stub.destroy(channel, request)

        assert_called(Project.soft_destroy(:_, :_))

        assert response.metadata.status.code ==
                 :OK
      end
    end

    test "when the project doesn't exist => returns a not found response" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      request =
        InternalApi.Projecthub.DestroyRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: Ecto.UUID.generate(),
          name: ""
        )

      {:ok, response} = Stub.destroy(channel, request)

      assert response.metadata.status.code ==
               :NOT_FOUND
    end
  end

  describe ".restore" do
    test "when a soft deleted project is set to be restored => restores the project and returns ok" do
      {:ok, channel} = GRPC.Stub.connect("localhost:50051")

      org_id = Ecto.UUID.generate()

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      {:ok, _} = Project.soft_destroy(project, %User{github_token: "token"})

      request =
        InternalApi.Projecthub.RestoreRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id
        )

      {:ok, response} = Stub.restore(channel, request)

      assert response.metadata.status.code == :OK
    end

    test "when a project that is not soft deleted and it is requested to be restored => returns a not found response" do
      {:ok, channel} = GRPC.Stub.connect("localhost:50051")

      org_id = Ecto.UUID.generate()

      {:ok, project} =
        Support.Factories.Project.create_with_repo(%{
          organization_id: org_id
        })

      request =
        InternalApi.Projecthub.RestoreRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id
        )

      {:ok, response} = Stub.restore(channel, request)

      assert response.metadata.status.code == :NOT_FOUND
    end
  end

  describe ".users" do
    # TODO
  end

  describe ".fork_and_create validations" do
    def fork_and_create_request_with_invalid_sem_approve_options(org_id: org_id, request_id: request_id) do
      InternalApi.Projecthub.ForkAndCreateRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(
            api_version: "",
            kind: "",
            req_id: request_id,
            org_id: org_id,
            user_id: "12345678-1234-5678-1234-567812345678"
          ),
        project:
          InternalApi.Projecthub.Project.new(
            metadata:
              InternalApi.Projecthub.Project.Metadata.new(
                name: "organization",
                id: "12345678-1234-5678-1234-567812345678",
                owner_id: "12345678-1234-5678-1234-567812345678",
                org_id: org_id,
                description: "A repo for testing SemaphoreCI features"
              ),
            spec:
              InternalApi.Projecthub.Project.Spec.new(
                repository:
                  InternalApi.Projecthub.Project.Spec.Repository.new(
                    url: "repo_url",
                    name: "repo_name",
                    owner: "repo_owner",
                    run_on: [:PULL_REQUESTS],
                    forked_pull_requests:
                      InternalApi.Projecthub.Project.Spec.Repository.ForkedPullRequests.new(
                        allowed_contributors: [],
                        allow_sem_approve_include_secrets: true,
                        allow_sem_approve_enable_cache: true
                      )
                  )
              )
          )
      )
    end

    test "returns failed precondition for invalid sem-approve options before forking" do
      request =
        fork_and_create_request_with_invalid_sem_approve_options(
          org_id: Ecto.UUID.generate(),
          request_id: Ecto.UUID.generate()
        )

      FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
        InternalApi.Feature.ListOrganizationFeaturesResponse.new(
          organization_features: [
            [
              feature: %{type: "sem_approve_options"},
              availability: InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 1)
            ]
          ]
        )
      end)

      with_mock RepositoryHubClient, [:passthrough],
        fork: fn _ ->
          raise "fork should not be called for invalid sem-approve settings"
        end do
        response = GrpcServer.fork_and_create(request, nil)

        assert response.metadata.status.code ==
                 InternalApi.Projecthub.ResponseMeta.Code.value(:FAILED_PRECONDITION)

        assert response.metadata.status.message =~
                 "Sem-approve options require forked pull requests to be enabled"

        assert response.metadata.status.message =~
                 "Sem-approve options require at least one trusted contributor"
      end
    end
  end

  describe ".fork_and_create" do
    @describetag :skip
    test "when everything is in order with request => forks and creates the project and returns ok" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      org_id = Ecto.UUID.generate()

      org_response =
        InternalApi.Organization.DescribeResponse.new(
          status: InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          organization:
            InternalApi.Organization.Organization.new(
              org_username: "organization",
              org_id: org_id
            )
        )

      FunRegistry.set!(Support.FakeServices.OrganizationService, :describe, org_response)

      request =
        InternalApi.Projecthub.ForkAndCreateRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: org_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          project:
            InternalApi.Projecthub.Project.new(
              metadata:
                InternalApi.Projecthub.Project.Metadata.new(
                  name: "organization",
                  id: "12345678-1234-5678-1234-567812345678",
                  owner_id: "12345678-1234-5678-1234-567812345678",
                  org_id: org_id,
                  description: "A repo for testing SemaphoreCI features"
                ),
              spec:
                InternalApi.Projecthub.Project.Spec.new(
                  repository:
                    InternalApi.Projecthub.Project.Spec.Repository.new(
                      url: "repo_url",
                      name: "repo_name",
                      owner: "repo_owner"
                    )
                )
            )
        )

      repo = %{url: "repo_forked_url"}
      repo_details = %{private: true}
      {:ok, project} = Support.Factories.Project.create()

      {:ok, _} =
        Support.Factories.Repository.create(%{
          project_id: project.id
        })

      with_mocks([
        {Fork, [], [fork: fn _repo, _token -> {:ok, repo} end]},
        {RepoChecker, [], [run: fn _, _user, _url, _ -> {:ok, repo_details} end]},
        {Project, [:passthrough], [create: fn _a, _u, _o, _p, _r, _i -> {:ok, project} end]}
      ]) do
        {:ok, response} = Stub.fork_and_create(channel, request)
        _user = %User{id: "12345678-1234-5678-1234-567812345678", name: "example", github_token: "token"}
        _org = %Organization{id: org_id, username: "organization", open_source: false}

        _project_params = %{
          allowed_contributors: "",
          allowed_secrets: "",
          allow_sem_approve_enable_cache: false,
          allow_sem_approve_include_secrets: false,
          build_branch: true,
          build_forked_pr: false,
          build_pr: false,
          build_tag: true,
          description: request.project.metadata.description,
          name: request.project.metadata.name,
          public: false
        }

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

        assert response.project
      end
    end
  end

  describe ".github_app_switch" do
    test "when project exists -> switches it to github_app as the requester" do
      {:ok, channel} =
        GRPC.Stub.connect("localhost:50051",
          interceptors: [
            Projecthub.Util.GRPC.ClientRequestIdInterceptor,
            Projecthub.Util.GRPC.ClientLoggerInterceptor,
            Projecthub.Util.GRPC.ClientRunAsyncInterceptor
          ]
        )

      {:ok, project} = Support.Factories.Project.create_with_repo()

      req =
        InternalApi.Projecthub.GithubAppSwitchRequest.new(
          metadata:
            InternalApi.Projecthub.RequestMeta.new(
              api_version: "",
              kind: "",
              req_id: "",
              org_id: project.organization_id,
              user_id: "12345678-1234-5678-1234-567812345678"
            ),
          id: project.id
        )

      with_mock Projecthub.RepositoryHubClient, [:passthrough], [] do
        {:ok, response} = Stub.github_app_switch(channel, req)

        assert response.metadata.status ==
                 InternalApi.Projecthub.ResponseMeta.Status.new(code: :OK)

        [update_request] =
          for {_pid, {Projecthub.RepositoryHubClient, :update, [params | _]}, _result} <-
                :meck.history(Projecthub.RepositoryHubClient),
              do: params

        assert update_request.integration_type ==
                 InternalApi.RepositoryIntegrator.IntegrationType.value(:GITHUB_APP)

        assert update_request.user_id == "12345678-1234-5678-1234-567812345678"
      end
    end
  end

  defp create_cut_timestamp do
    DateTime.utc_now()
    |> DateTime.to_unix(:second)
    |> Integer.floor_div(1000)
  end

  defp describe_project(project, opts) do
    {:ok, channel} =
      GRPC.Stub.connect("localhost:50051",
        interceptors: [
          Projecthub.Util.GRPC.ClientRequestIdInterceptor,
          Projecthub.Util.GRPC.ClientLoggerInterceptor,
          Projecthub.Util.GRPC.ClientRunAsyncInterceptor
        ]
      )

    request =
      InternalApi.Projecthub.DescribeRequest.new(
        metadata:
          InternalApi.Projecthub.RequestMeta.new(
            api_version: "",
            kind: "",
            req_id: "",
            org_id: project.organization_id,
            user_id: "12345678-1234-5678-1234-567812345678"
          ),
        id: project.id,
        name: project.name,
        detailed: Keyword.fetch!(opts, :detailed)
      )

    Stub.describe(channel, request)
  end

  defp enable_just_run_feature do
    FunRegistry.set!(Support.FakeServices.FeatureService, :list_organization_features, fn _req, _ ->
      availability = InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 10)

      InternalApi.Feature.ListOrganizationFeaturesResponse.new(
        organization_features: [
          [feature: %{type: "max_projects_in_org"}, availability: availability],
          [
            feature: %{type: "just_run"},
            availability: InternalApi.Feature.Availability.new(state: :ENABLED, quantity: 1)
          ]
        ]
      )
    end)
  end
end
