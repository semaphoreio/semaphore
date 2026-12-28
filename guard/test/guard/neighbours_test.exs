defmodule Guard.NeighboursTest do
  @moduledoc """
  What this service sends to the services that it asks, and how it reads their answers. The
  other side reads and writes bytes, see `Support.Neighbour`.
  """

  use Guard.RepoCase, async: false

  import Support.Wire, only: [int: 2, message: 2, string: 2]

  alias Guard.Api
  alias Support.{Neighbour, Wire}

  @project_service "InternalApi.Projecthub.ProjectService"
  @organization_service "InternalApi.Organization.OrganizationService"
  @user_id "00000000-0000-4000-8000-000000000001"
  @org_id "00000000-0000-4000-8000-000000000002"

  # A field and an enum value that were added after these stubs were made
  @later string(90, "later")
  @unknown_value 77

  describe "projects of a user" do
    test "are found when the answer has one" do
      Neighbour.replace(:projecthub_grpc_endpoint, fn method, request ->
        assert method == @project_service <> "/List"
        assert Wire.values(request, 3) == [@user_id]
        assert Wire.value(request, 1) == string(5, @user_id)
        assert Wire.value(request, 2) == int(1, 1) <> int(2, 100)
        {:ok, [projects_meta(0), project("p1", @org_id), @later]}
      end)

      assert Api.Project.user_has_any_project?(@user_id)
    end

    test "are not found when there is none" do
      Neighbour.replace(:projecthub_grpc_endpoint, fn _, _ -> {:ok, projects_meta(0)} end)
      refute Api.Project.user_has_any_project?(@user_id)
    end

    test "keep an account from being deleted" do
      user = insert_user()

      Neighbour.replace(:projecthub_grpc_endpoint, fn _, _ ->
        {:ok, [projects_meta(0), project("p1", @org_id)]}
      end)

      answer = Wire.call("InternalApi.User.UserService/DeleteWithOwnedOrgs", string(1, user.id))

      assert answer.status == "3"
      assert answer.message == "You still own projects — transfer or delete them first."
      assert Guard.FrontRepo.get(Guard.FrontRepo.User, user.id)
    end
  end

  describe "projects of an organization" do
    test "are all deleted, page by page" do
      test = self()

      Neighbour.replace(:projecthub_grpc_endpoint, fn
        @project_service <> "/List", request ->
          assert Wire.value(request, 1) == string(4, @org_id)
          [{1, page}, {2, 100}] = request |> Wire.value(2) |> Wire.fields()
          ids = if page == 1, do: 1..100, else: 101..103
          foreign = if page == 2, do: project("other", "another organization"), else: ""
          {:ok, [projects_meta(0), Enum.map(ids, &project("p#{&1}", @org_id)), foreign]}

        @project_service <> "/Destroy", request ->
          assert Wire.value(request, 1) == string(4, @org_id) <> string(5, "owner")
          send(test, {:deleted, Wire.value(request, 2)})
          {:ok, projects_meta(0)}
      end)

      assert Api.Project.destroy_all_projects_by_org_id(@org_id) == :ok

      deleted =
        for _ <- 1..103 do
          assert_receive {:deleted, id}
          id
        end

      assert Enum.sort(deleted) == Enum.sort(for n <- 1..103, do: "p#{n}")
      refute_received {:deleted, _}
    end

    test "are not deleted without a good list" do
      for answer <- [{:ok, projects_meta(2)}, {:error, 13, "no"}] do
        Neighbour.replace(:projecthub_grpc_endpoint, fn @project_service <> "/List", _ ->
          answer
        end)

        assert {:error, "Failed to retrieve projects for org " <> _} =
                 Api.Project.destroy_all_projects_by_org_id(@org_id)
      end
    end
  end

  describe "an organization" do
    test "is read with all its fields" do
      Neighbour.replace(:organization_grpc_endpoint, fn method, request ->
        assert method == @organization_service <> "/Describe"
        assert request == string(1, @org_id)
        {:ok, [status(0), message(2, [organization(), @later])]}
      end)

      organization = Api.Organization.fetch(@org_id)
      assert organization.org_id == @org_id
      assert organization.org_username == "zar"
      assert organization.name == "Žar"
      assert organization.owner_id == @user_id
      assert organization.allowed_id_providers == ["okta", "oidc"]
      assert organization.created_at.seconds == 1_700_000_000
      assert organization.suspended == false
    end

    test "is nil when the answer says no, and an exception when there is none" do
      for code <- [1, @unknown_value] do
        Neighbour.replace(:organization_grpc_endpoint, fn _, _ ->
          {:ok, [status(code), message(2, organization())]}
        end)

        assert Api.Organization.fetch(@org_id) == nil
        assert Api.Organization.list() == []
      end

      Neighbour.replace(:organization_grpc_endpoint, fn _, _ -> {:error, 5, "no"} end)
      assert_raise MatchError, fn -> Api.Organization.fetch(@org_id) end
    end

    test "is the first one of the list, oldest first" do
      Neighbour.replace(:organization_grpc_endpoint, fn method, request ->
        assert method == @organization_service <> "/List"
        assert Wire.fields(request) |> Enum.sort() == [{4, 1}, {5, 10}]
        {:ok, [status(0), message(2, organization()), message(2, string(4, "second"))]}
      end)

      assert [%{org_id: @org_id}, %{org_id: "second"}] = Api.Organization.list()
    end
  end

  test "a role is given in the name of the organization's owner" do
    test = self()

    Neighbour.replace(:organization_grpc_endpoint, fn _, _ ->
      {:ok, [status(0), message(2, organization())]}
    end)

    Neighbour.replace(:rbac_grpc_endpoint, fn
      "InternalApi.RBAC.RBAC/ListRoles", request ->
        assert request == string(1, @org_id) <> int(2, 1)

        {:ok,
         [
           message(1, [string(1, "r1"), string(2, "Owner"), int(4, 1)]),
           message(1, [string(1, "r2"), string(2, "Member"), int(4, @unknown_value)])
         ]}

      "InternalApi.RBAC.RBAC/AssignRole", request ->
        send(test, {:assigned, request})
        {:ok, ""}
    end)

    assert Api.Rbac.assign_org_role_by_name(@org_id, "u", "Member") == :ok

    assert_receive {:assigned, request}
    assignment = Wire.value(request, 1)
    assert Wire.value(request, 2) == @user_id
    assert Wire.value(assignment, 1) == "r2"
    assert Wire.value(assignment, 2) == string(2, "u")
    assert Wire.value(assignment, 3) == @org_id
  end

  test "features and machines keep their state, quantity and platform" do
    availability = fn state, quantity -> [int(1, state), int(2, quantity)] end

    feature = fn type, state, quantity ->
      message(1, [
        message(1, [string(1, type), string(3, "n"), string(4, "d")]),
        message(2, availability.(state, quantity))
      ])
    end

    machine = fn type, platform, state ->
      details = [string(1, type), int(3, platform), string(4, "2"), string(5, "4")]
      images = [string(6, "35"), string(7, "ubuntu2404"), string(8, "a"), string(8, "b")]
      message(1, [message(1, [details, images]), message(2, availability.(state, 5))])
    end

    Neighbour.replace(:feature_api_endpoint, fn
      "InternalApi.Feature.FeatureService/ListOrganizationFeatures", request ->
        assert request == string(1, @org_id)
        {:ok, [feature.("a", 0, 0), feature.("b", 1, 7), feature.("c", 2, 4_294_967_295)]}

      "InternalApi.Feature.FeatureService/ListOrganizationMachines", request ->
        assert request == string(1, @org_id)
        {:ok, [machine.("e1", 0, 2), machine.("a1", 1, 0), string(2, "e1")]}
    end)

    {:ok, features} = Guard.FeatureHubProvider.provide_features(@org_id, [])

    assert Enum.map(features, &{&1.type, &1.name, &1.description, &1.state, &1.quantity}) == [
             {"a", "n", "d", :disabled, 0},
             {"b", "n", "d", :zero_state, 7},
             {"c", "n", "d", :enabled, 4_294_967_295}
           ]

    {:ok, machines} = Guard.FeatureHubProvider.provide_machines(@org_id, [])

    assert Enum.map(machines, &{&1.type, &1.platform, &1.state, &1.quantity}) == [
             {"e1", "linux", :enabled, 5},
             {"a1", "mac", :disabled, 5}
           ]

    assert {:ok, %{type: "e1", vcpu: "2", ram: "4", disk: "35", available_os_images: ["a", "b"]}} =
             Guard.FeatureHubProvider.provide_default_machine(@org_id)
  end

  test "a feature with an unknown state fails the list" do
    Neighbour.replace(:feature_api_endpoint, fn _, _ ->
      {:ok, message(1, [message(1, string(1, "a")), message(2, int(1, @unknown_value))])}
    end)

    assert catch_error(Guard.FeatureHubProvider.provide_features(@org_id, []))
  end

  describe "the settings of a git provider" do
    setup do
      Cachex.clear(:config_cache)
      on_exit(fn -> Cachex.clear(:config_cache) end)
    end

    test "are the configured ones, and stay in the cache" do
      test = self()

      Neighbour.replace(:instance_config_grpc_endpoint, fn method, request ->
        assert method == "InternalApi.InstanceConfig.InstanceConfigService/ListConfigs"
        send(test, {:asked, request})

        {:ok,
         [
           config(1, 3, "wrong"),
           config(3, 2, "bitbucket"),
           config(1, 2, "github")
         ]}
      end)

      for _ <- 1..2 do
        assert {:ok, config} = Guard.Models.InstanceConfig.fetch_github_app_config()
        assert Guard.Models.InstanceConfig.field(config, "client_id") == "github"
      end

      assert_received {:asked, request}
      # A list of one enum, packed or not
      assert request in [string(1, <<1>>), int(1, 1)]
      refute_received {:asked, _}
    end

    test "are not found when none is configured, and that isn't remembered" do
      Neighbour.replace(:instance_config_grpc_endpoint, fn _, _ ->
        {:ok, [config(4, 1, "empty")]}
      end)

      assert Guard.Models.InstanceConfig.fetch_gitlab_app_config() == {:error, :not_found}

      Neighbour.replace(:instance_config_grpc_endpoint, fn _, _ -> {:error, 14, "down"} end)
      assert Guard.Models.InstanceConfig.fetch_gitlab_app_config() == {:error, :not_found}

      Neighbour.replace(:instance_config_grpc_endpoint, fn _, _ ->
        {:ok, [config(4, 2, "gitlab")]}
      end)

      assert {:ok, _} = Guard.Models.InstanceConfig.fetch_gitlab_app_config()
    end
  end

  test "sign-in settings of an organization" do
    Neighbour.replace(:okta_grpc_endpoint, fn "InternalApi.Okta.Okta/List", request ->
      assert request == string(1, @org_id)

      {:ok,
       [message(1, [string(2, @org_id), string(8, "https://idp.example.com/sso"), int(9, 1)])]}
    end)

    assert [%{org_id: @org_id, sso_url: "https://idp.example.com/sso"}] =
             Api.Okta.fetch_for_org(@org_id)

    Neighbour.replace(:okta_grpc_endpoint, fn _, _ -> {:error, 5, "no"} end)
    assert Api.Okta.fetch_for_org(@org_id) == []
  end

  test "text goes to the encryption and back, whatever bytes it has" do
    text = <<255, 0, 1>> <> "Žar"

    url =
      Neighbour.start(fn
        "InternalApi.Encryptor.Encryptor/Encrypt", request ->
          assert Wire.value(request, 2) == "context"
          {:ok, string(1, "x" <> Wire.value(request, 1))}

        "InternalApi.Encryptor.Encryptor/Decrypt", request ->
          "x" <> raw = Wire.value(request, 1)
          {:ok, string(1, raw)}
      end)

    assert {:ok, encrypted} = Guard.GRPCEncryptor.encrypt(text, "context", url: url)
    assert encrypted == "x" <> text
    assert Guard.GRPCEncryptor.decrypt(encrypted, "context", url: url) == {:ok, text}

    refusing = Neighbour.start(fn _, _ -> {:error, 13, "50% off, Žut"} end)

    assert {:error, {:error, %GRPC.RPCError{status: 13}}} =
             Guard.GRPCEncryptor.encrypt(text, "context", url: refusing)
  end

  defp status(0), do: message(1, "")
  defp status(code), do: message(1, int(1, code))

  defp projects_meta(0), do: message(1, message(6, ""))
  defp projects_meta(code), do: message(1, message(6, int(1, code)))

  defp project(id, org_id) do
    metadata = [string(1, "name"), string(2, id), string(3, "owner"), string(4, org_id)]
    message(3, message(1, metadata))
  end

  defp organization do
    [
      string(1, "zar"),
      message(2, int(1, 1_700_000_000)),
      string(4, @org_id),
      string(5, "Žar"),
      string(6, @user_id),
      string(13, "okta"),
      string(13, "oidc")
    ]
  end

  defp config(type, state, client_id) do
    fields = message(2, [string(1, "client_id"), string(2, client_id)])
    message(1, [int(1, type), fields, int(3, state)])
  end

  defp insert_user do
    {:ok, rbac_user} = Support.Factories.RbacUser.insert()
    {:ok, _} = Support.Factories.OIDCUser.insert(rbac_user.id)

    {:ok, user} =
      Support.Members.insert_user(
        id: rbac_user.id,
        email: rbac_user.email,
        name: rbac_user.name
      )

    user
  end
end
