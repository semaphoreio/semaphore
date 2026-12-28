defmodule Zebra.Neighbours.AnswersTest do
  @moduledoc """
  What zebra makes of the answers of other services: of each number that an enum can have, of
  numbers that this version doesn't know, and of text that isn't valid UTF-8.
  """
  use Zebra.DataCase

  alias InternalApi.{Cache, Feature, Organization, Projecthub, RepoProxy, Repository, Secrethub}
  alias InternalApi.Gofer.DeploymentTargets
  alias Support.{Neighbours, RawService}
  alias Zebra.Workers.JobRequestFactory, as: Factory

  @not_utf8 <<"caf", 0xE9>>

  defp answer(call, message = %module{}) do
    answer = module.encode(message)
    Neighbours.use_address(RawService.start(fn _name, _request -> {:ok, answer} end))
    Neighbours.call(call)
  end

  defp status(code), do: InternalApi.ResponseStatus.new(code: code, message: "why")

  describe "a status code" do
    test "of an organization" do
      answer = fn code ->
        Organization.DescribeResponse.new(
          status: status(code),
          organization: Organization.Organization.new(org_username: "acme")
        )
      end

      assert {:ok, %{org_username: "acme"}} = answer(:organization, answer.(0))

      assert {:stop_job_processing, "Organization org not found"} =
               answer(:organization, answer.(1))

      assert {:stop_job_processing, "Organization org not found"} =
               answer(:organization, answer.(9))

      assert {:ok, %{org_username: "acme"}} = answer(:quotas, answer.(0))
      assert {:error, %{status: %{code: 1}}} = answer(:quotas, answer.(1))
      assert {:error, %{status: %{code: 9}}} = answer(:quotas, answer.(9))
    end

    test "of a project" do
      answer = fn code ->
        status = Projecthub.ResponseMeta.Status.new(code: code)
        project_answer(metadata: Projecthub.ResponseMeta.new(status: status))
      end

      for {call, name} <- [project: "project", project_by_name: "my project"] do
        assert {:ok, %{id: "id"}} = answer(call, answer.(0))

        for code <- [2, 3, 9] do
          assert {:stop_job_processing, "Project #{name} not found"} ==
                   answer(call, answer.(code))
        end
      end
    end

    test "of a hook" do
      answer = fn code ->
        RepoProxy.DescribeResponse.new(
          status: status(code),
          hook: RepoProxy.Hook.new(hook_id: "id")
        )
      end

      assert {:commit, %{hook_id: "id"}} = answer(:hook, answer.(0))
      assert {:ignore, {:stop_job_processing, "Hook hook not found"}} = answer(:hook, answer.(1))
      assert {:ignore, {:stop_job_processing, "Hook hook not found"}} = answer(:hook, answer.(9))
    end

    test "of a cache" do
      answer = fn code ->
        cache = Cache.Cache.new(id: "id", credential: "key", url: "host:22")
        Cache.DescribeResponse.new(status: status(code), cache: cache)
      end

      assert {:ok, %{credential: "key", url: "host:22"}} = answer(:cache, answer.(0))
      assert {:ok, nil} = answer(:cache, answer.(1))
      assert {:ok, nil} = answer(:cache, answer.(9))
    end
  end

  test "the visibility of a project" do
    for {visibility, private, public} <- [{0, true, false}, {1, false, true}, {9, false, false}] do
      spec = Projecthub.Project.Spec.new(repository: project_repository(), visibility: visibility)
      assert {:ok, project} = answer(:project, project_answer(spec: spec))
      assert %{private: ^private, public: ^public} = project
    end
  end

  test "the permissions of a project" do
    spec =
      Projecthub.Project.Spec.new(
        repository: project_repository(),
        debug_permissions: [0, 1, 2, 3, 4, 5, 9],
        attach_permissions: [5]
      )

    assert {:ok, project} = answer(:project, project_answer(spec: spec))
    assert project.debug_permissions == [0, 1, 2, 3, 4, 5, 9]
    assert project.attach_permissions == [5]
  end

  test "the kind of a hook" do
    kinds = for {type, name} <- [{0, "branch"}, {1, "tag"}, {2, "pull-request"}], do: {type, name}

    for {type, name} <- kinds do
      assert {:commit, hook} = answer(:hook, hook_answer(git_ref_type: type))
      assert hook.git_ref_type == type

      assert %{"name" => "SEMAPHORE_GIT_REF_TYPE", "value" => Base.encode64(name)} in Factory.Repository.Job.reference_specific(
               hook
             )
    end

    assert {:commit, hook} = answer(:hook, hook_answer(git_ref_type: 9))
    assert_raise_any(fn -> Factory.Repository.Job.reference_specific(hook) end)
  end

  test "who may use a secret in a debug session" do
    for {debug, allowed} <- [{0, true}, {2, false}, {9, true}] do
      config = Secrethub.Secret.OrgConfig.new(debug_access: debug)
      metadata = Secrethub.Secret.Metadata.new(name: "aws")
      secret = Secrethub.Secret.new(metadata: metadata, org_config: config)

      assert {:ok, allowed} ==
               answer(:secret_settings, Secrethub.DescribeManyResponse.new(secrets: [secret]))
    end
  end

  test "the answer for a deployment target" do
    answers = [
      SYNCING_TARGET: 0,
      ACCESS_GRANTED: 1,
      BANNED_SUBJECT: 2,
      BANNED_OBJECT: 3,
      CORDONED_TARGET: 4,
      CORRUPTED_TARGET: 5
    ]

    for {name, number} <- answers do
      assert {:ok, name} == answer(:target, DeploymentTargets.VerifyResponse.new(status: number))
    end

    unknown = DeploymentTargets.VerifyResponse.new(status: 9)
    assert_raise_any(fn -> answer(:target, unknown) end)
  end

  test "the state of a feature" do
    for {number, state} <- [{0, :disabled}, {1, :zero_state}, {2, :enabled}] do
      assert {:ok, [%{type: "a", state: ^state, quantity: 7}]} =
               answer(:org_features, features_answer(number))
    end

    assert_raise_any(fn -> answer(:org_features, features_answer(9)) end)
  end

  test "the platform of a machine" do
    for {number, platform} <- [{0, "linux"}, {1, "mac"}] do
      assert {:ok, [%{type: "e1", platform: ^platform, state: :enabled}]} =
               answer(:org_machines, machines_answer(number))
    end

    assert_raise_any(fn -> answer(:org_machines, machines_answer(9)) end)
  end

  describe "text that isn't valid UTF-8" do
    test "in a hook" do
      message = hook_answer(git_ref_type: 0, branch_name: @not_utf8, commit_message: @not_utf8)

      assert {:commit, %{branch_name: @not_utf8, commit_message: @not_utf8} = hook} =
               answer(:hook, message)

      assert %{"name" => "SEMAPHORE_GIT_BRANCH", "value" => Base.encode64(@not_utf8)} in Factory.Repository.Job.reference_specific(
               hook
             )
    end

    test "in a secret" do
      variable = Secrethub.Secret.EnvVar.new(name: "KEY", value: @not_utf8)
      file = Secrethub.Secret.File.new(path: "a", content: @not_utf8)

      secret =
        Secrethub.Secret.new(
          metadata: Secrethub.Secret.Metadata.new(name: "aws"),
          data: Secrethub.Secret.Data.new(env_vars: [variable], files: [file])
        )

      assert {:ok, secrets} =
               answer(:secrets, Secrethub.CheckoutManyResponse.new(secrets: [secret]))

      assert [%{env_vars: [%{"value" => value}], files: [%{"content" => @not_utf8}]}] =
               secrets.job_secrets

      assert Base.decode64!(value) == @not_utf8
    end

    test "in a repository" do
      repository = Repository.Repository.new(name: @not_utf8, url: "url", provider: "github")

      message =
        Repository.DescribeResponse.new(repository: repository, private_ssh_key: @not_utf8)

      assert {:ok, %{name: @not_utf8}, @not_utf8} = answer(:repository, message)
    end
  end

  test "a field that this version doesn't know" do
    known = RepoProxy.DescribeResponse.encode(hook_answer(branch_name: "main"))
    # Field 200, with a text
    answer = known <> <<0xC2, 0x0C, 3, "new">>
    Neighbours.use_address(RawService.start(fn _name, _request -> {:ok, answer} end))

    assert {:commit, %{branch_name: "main"}} = Neighbours.call(:hook)
  end

  defp assert_raise_any(fun) do
    result =
      try do
        {:returned, fun.()}
      rescue
        _error -> :raised
      end

    assert result == :raised
  end

  defp project_answer(fields) do
    status = Projecthub.ResponseMeta.Status.new(code: 0)
    metadata = Projecthub.Project.Metadata.new(id: "id", name: "name")
    spec = fields[:spec] || Projecthub.Project.Spec.new(repository: project_repository())

    Projecthub.DescribeResponse.new(
      metadata: fields[:metadata] || Projecthub.ResponseMeta.new(status: status),
      project: Projecthub.Project.new(metadata: metadata, spec: spec)
    )
  end

  defp project_repository, do: Projecthub.Project.Spec.Repository.new(id: "repository")

  defp hook_answer(fields) do
    RepoProxy.DescribeResponse.new(status: status(0), hook: RepoProxy.Hook.new(fields))
  end

  defp features_answer(state) do
    availability = Feature.Availability.new(state: state, quantity: 7)

    Feature.ListOrganizationFeaturesResponse.new(
      organization_features: [
        Feature.OrganizationFeature.new(
          feature: Feature.Feature.new(type: "a"),
          availability: availability
        )
      ]
    )
  end

  defp machines_answer(platform) do
    availability = Feature.Availability.new(state: 2, quantity: 7)

    Feature.ListOrganizationMachinesResponse.new(
      organization_machines: [
        Feature.OrganizationMachine.new(
          machine: Feature.Machine.new(type: "e1", platform: platform),
          availability: availability
        )
      ]
    )
  end
end
