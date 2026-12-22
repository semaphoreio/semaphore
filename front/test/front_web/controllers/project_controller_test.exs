defmodule FrontWeb.ProjectControllerTest do
  use FrontWeb.ConnCase

  alias Support.Stubs.DB

  import Mock

  setup %{conn: conn} do
    Cacheman.clear(:front)

    Support.Stubs.init()
    Support.Stubs.build_shared_factories()
    Support.Stubs.PermissionPatrol.remove_all_permissions()

    user = DB.first(:users)
    organization = DB.first(:organizations)
    project = DB.first(:projects)
    branch = DB.first(:branches)

    conn =
      conn
      |> put_req_header("x-semaphore-user-id", user.id)
      |> put_req_header("x-semaphore-org-id", organization.id)

    [
      conn: conn,
      organization: organization,
      user: user,
      project: project,
      branch: branch
    ]
  end

  describe "GET index" do
    test "when the user is not authorized to view the org, it renders 404", %{conn: conn} do
      conn =
        conn
        |> get(project_path(build_conn(), :index))

      assert html_response(conn, 404) =~ "404"
    end

    test "when listing projects succeeds, it returns 200, lists projects and sets necessary assigns",
         %{conn: conn, organization: organization, user: user, project: project} do
      Support.Stubs.PermissionPatrol.add_permissions(
        organization.id,
        user.id,
        "organization.view"
      )

      GrpcMock.stub(
        RBACMock,
        :list_accessible_projects,
        InternalApi.RBAC.ListAccessibleProjectsResponse.new(project_ids: [project.id])
      )

      conn =
        conn
        |> get(project_path(build_conn(), :index))

      assert conn.assigns.title == organization.api_model.name
      assert Enum.any?(conn.assigns.categorized_projects)

      assert html_response(conn, 200) =~ "All projects in this organization"
    end
  end

  describe "GET edit_workflow" do
    test "populates sanitized agent types for workflow editor", %{
      conn: conn,
      project: project,
      organization: organization,
      user: user
    } do
      DB.clear(:workflows)
      DB.clear(:branches)
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      with_mock Front.Models.AgentType,
        list: fn _org_id -> {:ok, hosted_agent_types_fixture()} end do
        conn =
          conn
          |> get("/projects/#{project.name}/edit_workflow")

        assert html_response(conn, 200) =~ "workflow-editor-tabs"
        assert_sanitized_agent_types(conn.assigns.agent_types)
      end
    end

    test "when project doesn't have branches, it redirects to the onboarding template page",
         %{conn: conn, project: project, organization: organization, user: user} do
      DB.clear(:workflows)
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      conn =
        conn
        |> get("/projects/#{project.name}/edit_workflow")

      assert html_response(conn, 200) =~ "workflow-editor-tabs"
    end

    test "when project doesn't have branches but default branch has YAML file it shows editor",
         %{conn: conn, project: project, organization: organization, user: user} do
      DB.clear(:workflows)
      DB.clear(:branches)
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      conn =
        conn
        |> get("/projects/#{project.name}/edit_workflow")

      assert html_response(conn, 200) =~ "workflow-editor-tabs"
    end

    test "when project doesn't have branches, default branch has YAML file, and fetch job is started it shows editor",
         %{conn: conn, project: project, organization: organization, user: user} do
      DB.clear(:workflows)
      DB.clear(:branches)
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)
      Support.Stubs.Feature.enable_feature(organization.id, :wf_editor_via_jobs)

      Support.Stubs.Organization.put_settings(organization, %{
        "plan_machine_type" => "e2-standard-2",
        "plan_os_image" => "ubuntu2004"
      })

      conn =
        conn
        |> get("/projects/#{project.name}/edit_workflow")

      assert html_response(conn, 200) =~ "workflow-editor-tabs"

      job = DB.first(:job_specs)

      assert job.job_spec == expected_spec(project)
    end
  end

  defp expected_spec(project) do
    %InternalApi.ServerFarm.Job.JobSpec{
      job_name: "Workflow editor fetching files * #{project.name} * default_branch",
      agent: %InternalApi.ServerFarm.Job.JobSpec.Agent{
        machine: %InternalApi.ServerFarm.Job.JobSpec.Agent.Machine{
          type: "e2-standard-2",
          os_image: "ubuntu2004"
        },
        containers: [],
        image_pull_secrets: []
      },
      secrets: [],
      env_vars: [],
      files: [],
      commands: [
        "export SEMAPHORE_GIT_DEPTH=5",
        "checkout",
        "artifact push job .semaphore -d .workflow_editor/.semaphore"
      ],
      epilogue_always_commands: [],
      epilogue_on_pass_commands: [],
      epilogue_on_fail_commands: [],
      priority: 95,
      execution_time_limit: 10
    }
  end

  defp assert_sanitized_agent_types(agent_types) do
    assert %{agent_types: listed_agent_types, default_linux_os_image: default_linux_os_image} =
             agent_types

    linux_os_images =
      listed_agent_types
      |> Enum.filter(&(&1.platform == "LINUX"))
      |> Enum.map(& &1.os_image)
      |> Enum.uniq()

    refute "ubuntu1804" in linux_os_images
    refute "ubuntu2004" in linux_os_images
    assert default_linux_os_image in ["ubuntu2404", "ubuntu2204"]
    assert default_linux_os_image in linux_os_images
  end

  defp hosted_agent_types_fixture do
    %{
      agent_types: [
        %{
          type: "e1-standard-2",
          platform: "LINUX",
          specs: "2 vCPU, 4 GB RAM",
          os_image: "ubuntu2004",
          state: "ENABLED"
        },
        %{
          type: "e1-standard-2",
          platform: "LINUX",
          specs: "2 vCPU, 4 GB RAM",
          os_image: "ubuntu2204",
          state: "ENABLED"
        },
        %{
          type: "e1-standard-2",
          platform: "LINUX",
          specs: "2 vCPU, 4 GB RAM",
          os_image: "ubuntu2404",
          state: "ENABLED"
        },
        %{
          type: "a1-standard-4",
          platform: "MAC",
          specs: "4 vCPU, 8 GB RAM",
          os_image: "macos-xcode13",
          state: "ENABLED"
        }
      ],
      default_linux_os_image: "ubuntu2004",
      default_mac_os_image: "macos-xcode13"
    }
  end

  describe "GET show" do
    test "when the user can't authorize private project => returns 404", %{
      conn: conn,
      user: _user,
      organization: _organization,
      project: project
    } do
      conn =
        conn
        |> get("/projects/#{project.name}")

      assert html_response(conn, 404) =~ "404"
    end

    test "when the user can't authorize public project => returns 200", %{
      conn: conn,
      user: _user,
      organization: _organization,
      project: project
    } do
      Support.Stubs.Project.switch_project_visibility(project, "public")

      conn =
        conn
        |> get("/projects/#{project.name}")

      assert conn.assigns.authorization == :guest
      assert conn.assigns.anonymous == false
      refute conn.assigns[:layout_model]

      assert html_response(conn, 200) =~ "Blazing-fast build and deploy!"
      assert html_response(conn, 200) =~ project.name
    end

    test "when the project doesn't exist => returns 404", %{
      conn: conn,
      organization: organization,
      user: user
    } do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      conn =
        conn
        |> get("/projects/foo_bar")

      assert html_response(conn, 404) =~ "404"
    end

    test "when there are no workflows => returns 200", %{
      conn: conn,
      organization: organization,
      user: user,
      project: project
    } do
      Support.Stubs.PermissionPatrol.add_permissions(
        organization.id,
        user.id,
        project.id,
        "project.view"
      )

      DB.clear(:workflows)

      conn =
        conn
        |> get("/projects/#{project.name}?force_cold_boot=true")

      assert html_response(conn, 200) =~ "Anything to add"
    end

    test "encodes the repository owner in the page header", %{
      conn: conn,
      organization: organization,
      user: user,
      project: project
    } do
      Support.Stubs.PermissionPatrol.add_permissions(
        organization.id,
        user.id,
        project.id,
        "project.view"
      )

      DB.update(:projects, put_in(project.api_model.spec.repository.owner, "<b>x</b>"))

      html = conn |> get("/projects/#{project.name}") |> html_response(200)

      assert html =~ "&lt;b&gt;x&lt;/b&gt;/zebra"
      refute html =~ "<b>x</b>"
    end
  end

  describe "GET blocked" do
    test "encodes branch names in the page config", %{
      conn: conn,
      organization: organization,
      user: user,
      project: project
    } do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      FunRegistry.set!(Support.FakeServices.RepoProxyService, :list_blocked_hooks, fn _, _ ->
        InternalApi.RepoProxy.ListBlockedHooksResponse.new(
          status:
            InternalApi.ResponseStatus.new(code: InternalApi.ResponseStatus.Code.value(:OK)),
          hooks: [Support.Factories.RepoProxy.hook("<b>x</b>")]
        )
      end)

      html = conn |> get("/projects/#{project.name}/branches/blocked") |> html_response(200)

      assert html =~
               ~s|"display_name":"\\u003Cb\\u003Ex\\u003C/b\\u003E"|

      refute html =~ "<b>x</b>"
    end
  end

  describe "GET filtered_branches" do
    test "when everything is ok => renders the template", %{
      conn: conn,
      organization: organization,
      user: user,
      project: project,
      branch: branch
    } do
      Support.Stubs.PermissionPatrol.add_permissions(
        organization.id,
        user.id,
        project.id,
        "project.view"
      )

      conn =
        conn
        |> get("/projects/#{project.name}/filtered_branches?name_contains=master")

      assert json_response(conn, 200) == [
               %{
                 "id" => branch.id,
                 "type" => "branch",
                 "name" => branch.api_model.name,
                 "display_name" => branch.api_model.name,
                 "html_url" => "/branches/#{branch.id}"
               }
             ]
    end
  end

  describe "GET workflows" do
    setup %{project: project, organization: organization, user: user} = ctx do
      Support.Stubs.PermissionPatrol.add_permissions(
        organization.id,
        user.id,
        project.id,
        "project.view"
      )

      ctx
    end

    test "when user is not authenticated, but has 'requester' param, ignore it", %{
      conn: conn,
      project: project
    } do
      Support.Stubs.Project.switch_project_visibility(project, "public")

      conn =
        conn
        |> put_req_header("x-semaphore-user-anonymous", "true")
        |> delete_req_header("x-semaphore-user-id")
        |> get("/projects/#{project.name}/workflows?requester=true")

      assert html_response(conn, 200)
    end

    test "returns 200 when there are workflows", %{conn: conn, project: project} do
      conn =
        conn
        |> get("/projects/#{project.name}/workflows")

      assert html_response(conn, 200)
    end

    test "returns 200 when there are no workflows", %{conn: conn, project: project} do
      DB.clear(:workflows)

      conn =
        conn
        |> get("/projects/#{project.name}/workflows")

      assert html_response(conn, 200)
    end

    test "returns 200 with timeout message when workflow fetch times out", %{
      conn: conn,
      project: project
    } do
      with_mock Front.Models.Workflow, [:passthrough],
        list_latest_workflows: fn _ -> {:error, :timeout} end do
        conn =
          conn
          |> get("/projects/#{project.name}/workflows?force_cold_boot=true")

        assert html_response(conn, 200) =~ "Loading workflows timed out"
      end
    end

    test "returns 200 with fallback message when keyset workflow fetch fails", %{
      conn: conn,
      project: project,
      organization: organization
    } do
      rpc_error = %GRPC.RPCError{status: 2, message: "Internal Server Error"}

      Support.Stubs.Feature.setup_feature("project_page_all_pipelines",
        state: :ENABLED,
        quantity: 1
      )

      Support.Stubs.Feature.enable_feature(organization.id, :project_page_all_pipelines)

      with_mock Front.Models.Workflow, [:passthrough],
        list_keyset: fn _ -> {:error, rpc_error} end do
        conn =
          conn
          |> get("/projects/#{project.name}/workflows?force_cold_boot=true&listing=all_pipelines")

        assert html_response(conn, 200) =~ "load workflows right now"
      end
    end
  end

  describe "GET check_commit_job" do
    test "returns commit_sha read from artifacts if the job has passed",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job = Support.Stubs.DB.first(:jobs)
      Support.Stubs.Task.change_job_state(job, :finished, :passed)

      params = [
        path: ".workflow_editor/commit_sha.val",
        scope: "jobs",
        url: "https://localhost:9000/commit_sha.val"
      ]

      Support.Stubs.Artifacthub.create(job.id, params)

      with_mock HTTPoison, get: fn url -> mocked_get_file(url) end do
        conn =
          conn
          |> get("/projects/#{project.name}/check_commit_job?job_id=#{job.id}")

        assert response = json_response(conn, 200)
        assert response["commit_sha"] == "commit_sha_1"
      end
    end

    defp mocked_get_file(url) do
      if url == "https://localhost:9000/commit_sha.val" do
        {:ok, %{status_code: 200, body: "commit_sha_1"}}
      else
        {:ok, %{status_code: 404, body: "Invalid url"}}
      end
    end

    test "returns error if job can not be found",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job_id = UUID.uuid4()

      conn =
        conn
        |> get("/projects/#{project.name}/check_commit_job?job_id=#{job_id}")

      assert response = json_response(conn, 422)

      message = "Failed to commit changes to git repository."
      message = message <> " Please, contact support."
      assert response["error"] == message
    end

    test "returns error if commit job fails",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job = Support.Stubs.DB.first(:jobs)
      Support.Stubs.Task.change_job_state(job, :finished, :failed)

      conn =
        conn
        |> get("/projects/#{project.name}/check_commit_job?job_id=#{job.id}")

      assert response = json_response(conn, 422)

      message = "Failed to commit changes to git repository."
      message = message <> " Please, contact support."
      assert response["error"] == message
    end

    test "if job is still running, returns empty string as a commit_sha",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job = Support.Stubs.DB.first(:jobs)
      Support.Stubs.Task.change_job_state(job, :running)

      conn =
        conn
        |> get("/projects/#{project.name}/check_commit_job?job_id=#{job.id}")

      assert response = json_response(conn, 200)
      assert response["commit_sha"] == ""
    end
  end

  describe "GET fetch_yaml_artifacts" do
    test "returns signed URLs to artifacts if the job has passed",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job = Support.Stubs.DB.first(:jobs)
      Support.Stubs.Task.change_job_state(job, :finished, :passed)

      Support.Stubs.Artifacthub.create(job.id,
        path: ".workflow_editor/.semaphore/semaphore.yml",
        scope: "jobs",
        url: "https://localhost:9000/.workflow_editor/.semaphore/semaphore.yml"
      )

      Support.Stubs.Artifacthub.create(job.id,
        path: ".workflow_editor/.semaphore/release.yml",
        scope: "jobs",
        url: "https://localhost:9000/.workflow_editor/.semaphore/release.yml"
      )

      conn =
        conn
        |> get("/projects/#{project.name}/fetch_yaml_artifacts?job_id=#{job.id}")

      assert response = json_response(conn, 200)

      assert response["signed_urls"] == %{
               ".semaphore/semaphore.yml" =>
                 "https://localhost:9000/.workflow_editor/.semaphore/semaphore.yml",
               ".semaphore/release.yml" =>
                 "https://localhost:9000/.workflow_editor/.semaphore/release.yml"
             }

      assert response["finished"] == true
    end

    test "returns error if job can not be found",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job_id = UUID.uuid4()

      conn =
        conn
        |> get("/projects/#{project.name}/fetch_yaml_artifacts?job_id=#{job_id}")

      assert response = json_response(conn, 422)

      message = "Failed to fetch Semaphore YAML files from the git repository."
      message = message <> " Please, contact support."
      assert response["error"] == message
    end

    test "returns error if fetch yaml job fails",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job = Support.Stubs.DB.first(:jobs)
      Support.Stubs.Task.change_job_state(job, :finished, :failed)

      conn =
        conn
        |> get("/projects/#{project.name}/fetch_yaml_artifacts?job_id=#{job.id}")

      assert response = json_response(conn, 422)

      message = "Failed to fetch Semaphore YAML files from the git repository."
      message = message <> " Please, contact support."
      assert response["error"] == message
    end

    test "if job is still running, return empty map of signed URLs and set finished to false",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)

      job = Support.Stubs.DB.first(:jobs)
      Support.Stubs.Task.change_job_state(job, :running)

      conn =
        conn
        |> get("/projects/#{project.name}/fetch_yaml_artifacts?job_id=#{job.id}")

      assert response = json_response(conn, 200)
      assert response["signed_urls"] == %{}
      assert response["finished"] == false
    end
  end

  describe "POST commit_config" do
    test "if commit via job feature is on the commit job is created",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)
      Support.Stubs.Feature.enable_feature(organization.id, :wf_editor_via_jobs)

      Support.Stubs.Organization.put_settings(organization, %{
        "plan_machine_type" => "e2-standard-2",
        "plan_os_image" => "ubuntu2004"
      })

      parameters = %{
        "branch" => "new-branch",
        "commit_message" => "Update Semaphore configuration",
        "initial_branch" => "master",
        "target_branch" => "new-branch",
        "modified_files" => [
          %Plug.Upload{
            filename: ".semaphore/semaphore.yml",
            path: "test/fixture/yamls/saas/semaphore.yml",
            content_type: "text/yaml"
          },
          %Plug.Upload{
            filename: ".semaphore/deploy.yml",
            path: "test/fixture/yamls/saas/deploy.yml",
            content_type: "text/yaml"
          }
        ],
        "deleted_files" => [
          %Plug.Upload{
            filename: ".semaphore/staging.yml",
            path: "test/fixture/yamls/saas/staging.yml",
            content_type: "text/yaml"
          }
        ]
      }

      conn =
        conn
        |> post("/projects/#{project.name}/commit_config", parameters)

      assert response = json_response(conn, 201)
      assert response["branch"] == "new-branch"
      assert response["message"] == "Commiting changes to git repository."
      assert response["wait"] == true
      assert response["job_id"] != ""
      assert response["commit_sha"] == ""

      job_id = response["job_id"]

      record = DB.find(:job_specs, job_id)
      assert record.job_spec == expected_spec()

      Support.Stubs.Feature.disable_feature(project.org_id, :wf_editor_via_jobs)
    end

    test "if commit via job feature is off the commit is created via repohub",
         %{conn: conn, project: project, organization: organization, user: user} do
      Support.Stubs.PermissionPatrol.allow_everything(organization.id, user.id)
      Support.Stubs.Feature.disable_feature(project.org_id, :wf_editor_via_jobs)

      parameters = %{
        "branch" => "new-branch",
        "commit_message" => "Update Semaphore configuration",
        "modified_files" => [
          %Plug.Upload{
            filename: ".semaphore/semaphore.yml",
            path: "test/fixture/yamls/saas/semaphore.yml",
            content_type: "text/yaml"
          },
          %Plug.Upload{
            filename: ".semaphore/deploy.yml",
            path: "test/fixture/yamls/saas/deploy.yml",
            content_type: "text/yaml"
          }
        ],
        "deleted_files" => [
          %Plug.Upload{
            filename: ".semaphore/staging.yml",
            path: "test/fixture/yamls/saas/staging.yml",
            content_type: "text/yaml"
          }
        ]
      }

      conn =
        conn
        |> post("/projects/#{project.name}/commit_config", parameters)

      assert response = json_response(conn, 201)
      assert response["branch"] == "new-branch"
      assert response["message"] == "Config committed. Waiting for Workflow to start."
      assert response["wait"] == true
      assert response["job_id"] == ""
      assert response["commit_sha"] != ""
    end
  end

  defp expected_spec do
    %InternalApi.ServerFarm.Job.JobSpec{
      job_name: "Commiting changes from workflow editor to branch new-branch",
      agent: %InternalApi.ServerFarm.Job.JobSpec.Agent{
        machine: %InternalApi.ServerFarm.Job.JobSpec.Agent.Machine{
          type: "e2-standard-2",
          os_image: "ubuntu2004"
        },
        containers: [],
        image_pull_secrets: []
      },
      secrets: [],
      env_vars: [],
      files: [
        %InternalApi.ServerFarm.Job.JobSpec.File{
          path: ".workflow_editor/git_username.txt",
          content: "eC1vYXV0aC10b2tlbg=="
        },
        %InternalApi.ServerFarm.Job.JobSpec.File{
          path: ".workflow_editor/git_password.txt",
          content: "dmFsaWRfdG9rZW5fdmFsdWU="
        },
        %InternalApi.ServerFarm.Job.JobSpec.File{
          path: ".changed_files/.semaphore/semaphore.yml",
          content: File.read!("test/fixture/yamls/saas/semaphore.yml") |> Base.encode64()
        },
        %InternalApi.ServerFarm.Job.JobSpec.File{
          path: ".changed_files/.semaphore/deploy.yml",
          content: File.read!("test/fixture/yamls/saas/deploy.yml") |> Base.encode64()
        }
      ],
      commands: [
        "export GIT_USERNAME=$(cat .workflow_editor/git_username.txt)",
        "export GIT_PASSWORD=$(cat .workflow_editor/git_password.txt)",
        "export GIT_REPO_URL=\"${SEMAPHORE_GIT_URL/://}\"",
        "export GIT_REPO_URL=\"${GIT_REPO_URL/#git@ssh.bitbucket.org\\//git@bitbucket.org/}\"",
        "export GIT_REPO_URL=\"${GIT_REPO_URL/git@/https:\/\/$GIT_USERNAME:$GIT_PASSWORD@}\"",
        "export SEMAPHORE_GIT_BRANCH=master",
        "checkout",
        "git checkout -b new-branch",
        "mkdir -p ./.semaphore",
        "mv ../.changed_files/.semaphore/semaphore.yml ./.semaphore/semaphore.yml",
        "mkdir -p ./.semaphore",
        "mv ../.changed_files/.semaphore/deploy.yml ./.semaphore/deploy.yml",
        "rm .semaphore/staging.yml || true",
        "git config --global user.name Test Test the 3rd",
        "git config --global user.email jane.doe@example.com",
        "git add .",
        "git commit -m \"Update Semaphore configuration\"",
        "git push $GIT_REPO_URL HEAD",
        "git rev-parse HEAD > commit_sha.val",
        "artifact push job commit_sha.val -d .workflow_editor/commit_sha.val"
      ],
      epilogue_always_commands: [],
      epilogue_on_pass_commands: [],
      epilogue_on_fail_commands: [],
      priority: 95,
      execution_time_limit: 10
    }
  end
end
