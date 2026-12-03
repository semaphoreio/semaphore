defmodule Zebra.Workers.JobRequestFactory.RegistryTest do
  use Zebra.DataCase

  import ExUnit.CaptureLog

  alias Zebra.Workers.JobRequestFactory.Registry
  alias InternalApi.ResponseStatus

  @org_id Ecto.UUID.generate()
  @host "registry.example.com"
  @password "registry-password"

  describe ".find" do
    test "asks cachehub for the organization's credentials with the given validity" do
      test_pid = self()

      GrpcMock.stub(Support.FakeServers.RegistryApi, :get_credentials, fn req, _ ->
        send(test_pid, {:get_credentials, req})
        credentials()
      end)

      assert {:ok, credentials} = Registry.find(@org_id, nil, 7_200)
      assert credentials == credentials()

      assert_received {:get_credentials, req}
      assert req.organization_id == @org_id
      assert req.min_validity_seconds == 7_200
      assert req.job_id == ""
      assert req.refresh_validity_seconds == 0
    end

    test "asks for a refresh grant for the job when given one" do
      test_pid = self()
      job_id = Ecto.UUID.generate()
      project_id = Ecto.UUID.generate()

      GrpcMock.stub(Support.FakeServers.RegistryApi, :get_credentials, fn req, _ ->
        send(test_pid, {:get_credentials, req})
        credentials()
      end)

      assert {:ok, _credentials} =
               Registry.find(@org_id, nil, 7_200,
                 job_id: job_id,
                 project_id: project_id,
                 validity_seconds: 9_000
               )

      assert_received {:get_credentials, req}
      assert req.job_id == job_id
      assert req.project_id == project_id
      assert req.refresh_validity_seconds == 9_000
    end

    test "logs a warning and returns {:ok, nil} on a non-OK status" do
      GrpcMock.stub(Support.FakeServers.RegistryApi, :get_credentials, fn _, _ ->
        %{credentials() | status: ResponseStatus.new(code: ResponseStatus.Code.value(:BAD_PARAM))}
      end)

      log =
        capture_log(fn ->
          assert {:ok, nil} = Registry.find(@org_id, nil, 7_200)
        end)

      assert log =~ "non-OK status for registry credentials"
      assert log =~ @org_id
      refute log =~ @password
    end

    test "logs a warning and returns {:ok, nil} when a credential is blank" do
      GrpcMock.stub(Support.FakeServers.RegistryApi, :get_credentials, fn _, _ ->
        %{credentials() | password: ""}
      end)

      log =
        capture_log(fn ->
          assert {:ok, nil} = Registry.find(@org_id, nil, 7_200)
        end)

      assert log =~ "incomplete registry credentials"
    end

    test "logs a warning and returns {:ok, nil} when cachehub raises" do
      GrpcMock.stub(Support.FakeServers.RegistryApi, :get_credentials, fn _, _ ->
        raise "boom"
      end)

      log =
        capture_log(fn ->
          assert {:ok, nil} = Registry.find(@org_id, nil, 7_200)
        end)

      assert log =~ "Failed to fetch registry credentials from cachehub"
      assert log =~ @org_id
    end

    test "forked PR gets no credentials, even when approved to use the cache" do
      test_pid = self()

      GrpcMock.stub(Support.FakeServers.RegistryApi, :get_credentials, fn _, _ ->
        send(test_pid, :get_credentials_called)
        raise "cachehub should not be asked for registry credentials"
      end)

      repo = %{pr_slug: "contributor/repo", repo_slug: "org/repo", approval_enable_cache: true}

      assert {:ok, nil} = Registry.find(@org_id, repo, 7_200)
      refute_received :get_credentials_called
    end

    test "a pull request from the same repository gets credentials" do
      GrpcMock.stub(Support.FakeServers.RegistryApi, :get_credentials, fn _, _ ->
        credentials()
      end)

      repo = %{pr_slug: "org/repo", repo_slug: "org/repo"}

      assert {:ok, credentials} = Registry.find(@org_id, repo, 7_200)
      assert credentials == credentials()
    end
  end

  describe ".env_vars" do
    test "no credentials => no variables" do
      assert Registry.env_vars(nil, []) == {:ok, []}
    end

    test "host, the organization's URL, username and password" do
      assert Registry.env_vars(credentials(), ["A"]) ==
               {:ok,
                [
                  %{"name" => "SEMAPHORE_REGISTRY_HOST", "value" => Base.encode64(@host)},
                  %{
                    "name" => "SEMAPHORE_REGISTRY_URL",
                    "value" => Base.encode64("#{@host}/orgs/#{@org_id}")
                  },
                  %{"name" => "SEMAPHORE_REGISTRY_USERNAME", "value" => Base.encode64("AWS")},
                  %{"name" => "SEMAPHORE_REGISTRY_PASSWORD", "value" => Base.encode64(@password)},
                  %{
                    "name" => "SEMAPHORE_REGISTRY_EXPIRES_AT",
                    "value" => Base.encode64("1800000000")
                  }
                ]}
    end

    test "a refresh grant comes with its URL when the job API is configured" do
      credentials = %{credentials() | refresh_token: "grant"}
      names = fn {:ok, vars} -> Enum.map(vars, & &1["name"]) end

      refute "SEMAPHORE_REGISTRY_REFRESH_TOKEN" in names.(Registry.env_vars(credentials, []))

      for url <- ["http://cachehub.example.com", "cachehub.example.com", "https://", " "] do
        Application.put_env(:zebra, :cachehub_job_api_url, url)
        refute "SEMAPHORE_REGISTRY_REFRESH_TOKEN" in names.(Registry.env_vars(credentials, []))
      end

      Application.put_env(:zebra, :cachehub_job_api_url, "https://cachehub.example.com")
      on_exit(fn -> Application.delete_env(:zebra, :cachehub_job_api_url) end)

      {:ok, vars} = Registry.env_vars(credentials, [])
      values = Map.new(vars, &{&1["name"], Base.decode64!(&1["value"])})

      assert values["SEMAPHORE_REGISTRY_REFRESH_TOKEN"] == "grant"

      assert values["SEMAPHORE_REGISTRY_REFRESH_URL"] ==
               "https://cachehub.example.com/api/v1/credentials/registry"

      refute "SEMAPHORE_REGISTRY_REFRESH_TOKEN" in names.(Registry.env_vars(credentials(), []))
    end

    test "sets none when the job sets a SEMAPHORE_REGISTRY_* variable itself" do
      assert Registry.env_vars(credentials(), ["SEMAPHORE_REGISTRY_URL"]) == {:ok, []}
      assert Registry.env_vars(credentials(), ["semaphore_registry_password"]) == {:ok, []}
    end

    test "variables of other groups do not count" do
      assert {:ok, [_, _, _, _, _]} =
               Registry.env_vars(credentials(), ["SEMAPHORE_CACHE_S3_BUCKET", "DOCKER_HOST"])
    end
  end

  describe ".env_vars with copies in other regions" do
    @home_host "123456789012.dkr.ecr.us-east-1.amazonaws.com"
    @eu_host "123456789012.dkr.ecr.eu-central-1.amazonaws.com"

    test "each region's host and password, home first, after the home values" do
      credentials = %{
        credentials()
        | host: @home_host,
          replicas: [copy("eu-central-1", @eu_host, "eu-password")]
      }

      {:ok, vars} = Registry.env_vars(credentials, [])

      assert Enum.map(vars, & &1["name"]) == [
               "SEMAPHORE_REGISTRY_HOST",
               "SEMAPHORE_REGISTRY_URL",
               "SEMAPHORE_REGISTRY_USERNAME",
               "SEMAPHORE_REGISTRY_PASSWORD",
               "SEMAPHORE_REGISTRY_HOST_US_EAST_1",
               "SEMAPHORE_REGISTRY_PASSWORD_US_EAST_1",
               "SEMAPHORE_REGISTRY_HOST_EU_CENTRAL_1",
               "SEMAPHORE_REGISTRY_PASSWORD_EU_CENTRAL_1",
               "SEMAPHORE_REGISTRY_EXPIRES_AT"
             ]

      values = values(vars)
      assert values["SEMAPHORE_REGISTRY_HOST"] == @home_host
      assert values["SEMAPHORE_REGISTRY_URL"] == "#{@home_host}/orgs/#{@org_id}"
      assert values["SEMAPHORE_REGISTRY_PASSWORD"] == @password
      assert values["SEMAPHORE_REGISTRY_HOST_US_EAST_1"] == @home_host
      assert values["SEMAPHORE_REGISTRY_PASSWORD_US_EAST_1"] == @password
      assert values["SEMAPHORE_REGISTRY_HOST_EU_CENTRAL_1"] == @eu_host
      assert values["SEMAPHORE_REGISTRY_PASSWORD_EU_CENTRAL_1"] == "eu-password"
    end

    test "copies with a malformed region, a blank field or the home region are left out" do
      bad = [
        copy("EU-CENTRAL-1", @eu_host, "p"),
        copy("eu-central-1 x", @eu_host, "p"),
        copy("eu-central-1\nX=1", @eu_host, "p"),
        copy("us-east-1", @home_host, "p"),
        copy("eu-west-1", " ", "p"),
        copy("eu-west-2", "h", ""),
        copy("eu-west-3", "h", nil),
        copy(nil, "h", "p")
      ]

      credentials = %{credentials() | host: @home_host, replicas: bad}
      assert {:ok, [_, _, _, _, _]} = Registry.env_vars(credentials, [])

      credentials = %{
        credentials
        | replicas: bad ++ [copy("eu-central-1", @eu_host, "eu-password")]
      }

      {:ok, vars} = Registry.env_vars(credentials, [])

      assert vars |> Enum.map(& &1["name"]) |> Enum.filter(&regional?/1) == [
               "SEMAPHORE_REGISTRY_HOST_US_EAST_1",
               "SEMAPHORE_REGISTRY_PASSWORD_US_EAST_1",
               "SEMAPHORE_REGISTRY_HOST_EU_CENTRAL_1",
               "SEMAPHORE_REGISTRY_PASSWORD_EU_CENTRAL_1"
             ]
    end

    test "one copy per region, the first one given" do
      credentials = %{
        credentials()
        | host: @home_host,
          replicas: [
            copy("eu-central-1", @eu_host, "first"),
            copy("eu-central-1", @eu_host, "second")
          ]
      }

      {:ok, vars} = Registry.env_vars(credentials, [])
      assert values(vars)["SEMAPHORE_REGISTRY_PASSWORD_EU_CENTRAL_1"] == "first"
      assert Enum.count(vars, &(&1["name"] == "SEMAPHORE_REGISTRY_HOST_EU_CENTRAL_1")) == 1
    end

    test "a home host with no region in it lists only the copies" do
      credentials = %{
        credentials()
        | replicas: [copy("eu-central-1", @eu_host, "eu-password")]
      }

      {:ok, vars} = Registry.env_vars(credentials, [])

      assert vars |> Enum.map(& &1["name"]) |> Enum.filter(&regional?/1) == [
               "SEMAPHORE_REGISTRY_HOST_EU_CENTRAL_1",
               "SEMAPHORE_REGISTRY_PASSWORD_EU_CENTRAL_1"
             ]
    end

    test "sets none when the job sets a SEMAPHORE_REGISTRY_* variable itself" do
      credentials = %{
        credentials()
        | host: @home_host,
          replicas: [copy("eu-central-1", @eu_host, "eu-password")]
      }

      assert Registry.env_vars(credentials, ["SEMAPHORE_REGISTRY_HOST_EU_CENTRAL_1"]) ==
               {:ok, []}

      assert Registry.env_vars(credentials, ["SEMAPHORE_REGISTRY_URL"]) == {:ok, []}
    end
  end

  defp copy(region, host, password),
    do: %InternalApi.Registry.RegionalRegistry{region: region, host: host, password: password}

  defp values(vars), do: Map.new(vars, &{&1["name"], Base.decode64!(&1["value"])})

  defp regional?(name),
    do: String.starts_with?(name, ["SEMAPHORE_REGISTRY_HOST_", "SEMAPHORE_REGISTRY_PASSWORD_"])

  defp credentials do
    InternalApi.Registry.GetCredentialsResponse.new(
      status: ResponseStatus.new(code: ResponseStatus.Code.value(:OK)),
      host: @host,
      repository_prefix: "orgs/#{@org_id}",
      username: "AWS",
      password: @password,
      expires_at: Google.Protobuf.Timestamp.new(seconds: 1_800_000_000)
    )
  end
end
