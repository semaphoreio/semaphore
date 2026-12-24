defmodule RepositoryHub.NeighboursTest do
  @moduledoc """
  What the callers of the other services get, over real connections: from a service that
  answers, one that fails, one that refuses, drops or ignores the connection.

  Each call opens a connection of its own, and nothing of it may stay behind.
  """

  use RepositoryHub.ServerActionCase, async: false

  import ExUnit.CaptureLog

  alias RepositoryHub.{
    Adapters,
    FeatureHubProvider,
    GithubAppId,
    GRPCEncryptor,
    Model,
    OrganizationClient,
    ProjecthubClient,
    RepositoryIntegratorClient,
    RepositoryModelFactory,
    ServiceAccountClient,
    SyncRepositoryAction,
    UserClient
  }

  @port 23_051
  @endpoint "127.0.0.1:#{@port}"
  @id "2d3cd4c3-6a1b-4f6c-9c5e-1f0a7f1b2c3d"
  @no_app_id %{status: GRPC.Status.unavailable(), message: "Can't fetch the GitHub App id from instance_config"}

  # Answers from what the test put into the application's environment.
  defmodule Answers do
    @moduledoc false
    def put(answer), do: Application.put_env(:repository_hub, __MODULE__, answer)

    def get(request, stream) do
      case Application.fetch_env!(:repository_hub, __MODULE__) do
        {:raise, status, message} -> raise GRPC.RPCError, status: status, message: message
        fun -> fun.(request, stream)
      end
    end
  end

  defmodule Users do
    @moduledoc false
    use GRPC.Server, service: InternalApi.User.UserService.Service
    def describe(request, stream), do: Answers.get(request, stream)
    def get_repository_token(request, stream), do: Answers.get(request, stream)
  end

  defmodule Projects do
    @moduledoc false
    use GRPC.Server, service: InternalApi.Projecthub.ProjectService.Service
    def describe(request, stream), do: Answers.get(request, stream)
    def list_keyset(request, stream), do: Answers.get(request, stream)
  end

  defmodule Tokens do
    @moduledoc false
    use GRPC.Server, service: InternalApi.RepositoryIntegrator.RepositoryIntegratorService.Service
    def get_token(request, stream), do: Answers.get(request, stream)
  end

  defmodule Organizations do
    @moduledoc false
    use GRPC.Server, service: InternalApi.Organization.OrganizationService.Service
    def describe(request, stream), do: Answers.get(request, stream)
  end

  defmodule ServiceAccounts do
    @moduledoc false
    use GRPC.Server, service: InternalApi.ServiceAccount.ServiceAccountService.Service
    def describe(request, stream), do: Answers.get(request, stream)
  end

  defmodule Encryption do
    @moduledoc false
    use GRPC.Server, service: InternalApi.Encryptor.Encryptor.Service
    def encrypt(request, stream), do: Answers.get(request, stream)
    def decrypt(request, stream), do: Answers.get(request, stream)
  end

  defmodule Features do
    @moduledoc false
    use GRPC.Server, service: InternalApi.Feature.FeatureService.Service
    def list_features(request, stream), do: Answers.get(request, stream)
    def list_organization_features(request, stream), do: Answers.get(request, stream)
  end

  defmodule Configs do
    @moduledoc false
    use GRPC.Server, service: InternalApi.InstanceConfig.InstanceConfigService.Service
    def list_configs(request, stream), do: Answers.get(request, stream)
  end

  defmodule Endpoint do
    @moduledoc false
    use GRPC.Endpoint

    run([Users, Projects, Tokens, Organizations, ServiceAccounts, Encryption, Features, Configs])
  end

  @endpoints [
    :user_grpc_server,
    :projecthub_grpc_server,
    :repository_integrator_grpc_server,
    :organization_grpc_endpoint,
    :feature_grpc_endpoint,
    :instance_config_grpc_endpoint
  ]

  setup do
    saved = Application.get_all_env(:repository_hub)

    on_exit(fn ->
      Application.delete_env(:repository_hub, Answers)
      Application.put_all_env(repository_hub: saved)
      Cachex.clear(:github_app_id_cache)
    end)

    Application.put_env(:repository_hub, :github_application_id, nil)
    Application.put_env(:repository_hub, :grpc_connector, RepositoryHub.GrpcConnection)
    Cachex.clear(:github_app_id_cache)
    use_endpoint(@endpoint)
  end

  defp use_endpoint(endpoint) do
    for name <- @endpoints, do: Application.put_env(:repository_hub, name, endpoint)
    Application.put_env(:repository_hub, :encryptor_under_test, endpoint)
    :ok
  end

  defp start_neighbour do
    start_supervised!({GRPC.Server.Supervisor, endpoint: Endpoint, port: @port, start_server: true})
  end

  # Every client, with a call that has a time limit of half a second where the client takes one.
  defp calls do
    encryptor = [url: Application.fetch_env!(:repository_hub, :encryptor_under_test)]
    opts = [timeout: 500]

    [
      user: fn -> UserClient.describe(@id, opts) end,
      user_token: fn -> UserClient.get_repository_token("github_oauth_token", @id, opts) end,
      project: fn -> ProjecthubClient.describe(@id, opts) end,
      projects: fn -> ProjecthubClient.list_keyset(@id, opts) end,
      app_token: fn -> RepositoryIntegratorClient.get_token(:GITHUB_APP, "a/b", "1", opts) end,
      organization: fn -> OrganizationClient.describe(@id, opts) end,
      service_account: fn -> ServiceAccountClient.describe(@id, @id, opts) end,
      encrypt: fn -> GRPCEncryptor.encrypt("raw", @id, encryptor) end,
      decrypt: fn -> GRPCEncryptor.decrypt("cypher", @id, encryptor) end,
      features: fn -> FeatureHubProvider.provide_features(@id) end,
      all_features: fn -> FeatureHubProvider.provide_features(nil) end,
      app_id: fn -> GithubAppId.get() end
    ]
  end

  defp call_all do
    calls()
    |> Enum.map(fn {name, call} -> {name, Task.async(call)} end)
    |> Enum.map(fn {name, task} -> {name, Task.await(task, 30_000)} end)
  end

  describe "a service that fails a call" do
    # The text goes on to the user, or is compared by our code. It must arrive as it was sent.
    for message <- [
          "Token for not found.",
          "Integration 'GITHUB_OAUTH_TOKEN' not found.",
          "100% of é, ж and 漢 \"quoted\" + %20 %C3",
          "two\nlines"
        ] do
      test "passes on #{inspect(message)}" do
        message = unquote(message)
        start_neighbour()
        Answers.put({:raise, GRPC.Status.not_found(), message})

        capture_log(fn ->
          results = call_all()

          for name <- [:user, :user_token, :project, :projects, :app_token, :organization, :service_account] do
            assert results[name] == {:error, message}
          end

          for name <- [:encrypt, :decrypt] do
            assert {:error, {:error, %GRPC.RPCError{status: 5, message: ^message}}} = results[name]
          end

          for name <- [:features, :all_features] do
            assert {:error, %GRPC.RPCError{status: 5, message: ^message}} = results[name]
          end

          assert results[:app_id] == {:error, @no_app_id}
        end)
      end
    end

    test "a sync without a usable token marks the repository as not connected" do
      start_neighbour()

      for {message, connected?} <- [
            {"Token for not found.", false},
            {"Integration 'GITHUB_OAUTH_TOKEN' not found.", false},
            {"User with id #{@id} not found", false},
            {"project a/b not found", false},
            {"Token for not found", true},
            {"internal error", true},
            {"", true}
          ] do
        # the project comes from the stub of the test setup, the user from the failing service
        Application.put_env(:repository_hub, :projecthub_grpc_server, "127.0.0.1:50051")
        Answers.put({:raise, GRPC.Status.not_found(), message})

        repository = RepositoryModelFactory.github_repo(connected: true)

        capture_log(fn ->
          assert SyncRepositoryAction.execute(Adapters.github_oauth(), repository.id) == {:error, message}
        end)

        assert {:ok, %{connected: ^connected?}} = Model.RepositoryQuery.get_by_id(repository.id)
      end
    end
  end

  describe "a service that can't be used" do
    test "refuses the connection: every call ends after five seconds" do
      capture_log(fn ->
        {time, results} = :timer.tc(fn -> call_all() end)

        assert_unreachable(results)
        assert time in 4_900_000..6_500_000
      end)
    end

    test "comes back while the call waits for it" do
      Answers.put(fn _request, _stream -> %InternalApi.User.DescribeResponse{user_id: "back"} end)

      call = Task.async(fn -> UserClient.describe(@id, timeout: 500) end)
      refute Task.yield(call, 1_200)
      start_neighbour()

      assert {:ok, %{user_id: "back"}} = Task.await(call, 5_000)
    end

    test "drops the connection at once: every call ends with an error" do
      listener = listen()

      drop = fn -> with {:ok, socket} <- :gen_tcp.accept(listener), do: :gen_tcp.close(socket) end
      start_supervised!({Task, fn -> drop |> Stream.repeatedly() |> Stream.run() end})

      capture_log(fn ->
        {time, results} = :timer.tc(fn -> call_all() end)

        assert Enum.all?(results, &match?({_name, {:error, _reason}}, &1))
        assert time < 12_000_000
      end)

      assert eventually(fn -> connections() == 0 end)
    end

    # The clients with a time limit of their own wait for up to twice that long.
    test "never answers: every call ends with an error" do
      listener = listen()

      hold = fn -> with {:ok, socket} <- :gen_tcp.accept(listener), do: greet(socket) end

      start_supervised!(
        {Task,
         fn ->
           Enum.each(1..100, fn _connection -> hold.() end)
           Process.sleep(:infinity)
         end}
      )

      capture_log(fn ->
        {time, results} = :timer.tc(fn -> call_all() end)

        assert Enum.all?(results, &match?({_name, {:error, _reason}}, &1))
        assert time < 12_000_000
      end)

      # such a connection is given 15 seconds to end
      assert eventually(fn -> connections() == 0 end, 400)
    end

    defp assert_unreachable(results) do
      for name <- [:user, :user_token, :project, :projects, :app_token, :organization, :service_account] do
        assert results[name] == {:error, ":timeout"}
      end

      assert results[:encrypt] == {:error, {:error, :timeout}}
      assert results[:decrypt] == {:error, {:error, :timeout}}
      assert results[:features] == {:error, {:unavailable, :timeout}}
      assert results[:all_features] == {:error, {:unavailable, :timeout}}
      assert results[:app_id] == {:error, @no_app_id}
    end
  end

  describe "a call" do
    test "carries the id of the request, or a new one" do
      test = self()
      start_neighbour()

      Answers.put(fn _request, stream ->
        send(test, {:id, GRPC.Stream.get_headers(stream)["x-semaphore-request-id"]})
        %InternalApi.User.DescribeResponse{user_id: @id}
      end)

      Logger.metadata(request_id: "known-id")
      assert {:ok, %{user_id: @id}} = UserClient.describe(@id)
      assert_receive {:id, "known-id"}

      Logger.reset_metadata()
      assert {:ok, _} = UserClient.describe(@id)
      assert_receive {:id, id} when is_binary(id) and id != ""
    end

    test "that fails is logged once, with the request" do
      start_neighbour()
      Answers.put({:raise, GRPC.Status.not_found(), "no user"})

      log = capture_log([level: :error], fn -> UserClient.describe(@id) end)

      assert length(String.split(log, "❌ describe failed in")) == 2
      assert log =~ @id
      assert log =~ "no user"
    end

    test "that succeeds is not logged, except for debugging" do
      start_neighbour()
      Answers.put(fn _request, _stream -> %InternalApi.User.DescribeResponse{user_id: @id} end)

      assert capture_log([level: :info], fn -> assert {:ok, _} = UserClient.describe(@id) end) == ""
      assert capture_log([level: :debug], fn -> UserClient.describe(@id) end) =~ "✅ describe in"
    end

    test "leaves no connection behind" do
      start_neighbour()
      Answers.put({:raise, GRPC.Status.not_found(), "no"})

      capture_log(fn -> for _ <- 1..10, do: call_all() end)

      assert eventually(fn -> connections() == 0 end)
    end

    test "leaves no connection behind when its caller is stopped" do
      start_neighbour()

      Answers.put(fn _request, _stream ->
        Process.sleep(300)
        %InternalApi.User.DescribeResponse{}
      end)

      callers =
        for delay <- 0..150, {_name, call} <- Enum.take(calls(), 1 + rem(delay, 3)) do
          pid = spawn(call)
          Process.sleep(rem(delay, 5))
          pid
        end

      for pid <- callers, do: Process.exit(pid, :kill)

      assert eventually(fn -> connections() == 0 end)
    end
  end

  # The runner doesn't wait for the end of the test process, so the port is closed here.
  defp listen do
    {:ok, listener} = :gen_tcp.listen(@port, [:binary, active: false, reuseaddr: true, backlog: 100])
    on_exit(fn -> :gen_tcp.close(listener) end)
    listener
  end

  # The first frame of an HTTP/2 server, after which nothing follows.
  defp greet(socket), do: :gen_tcp.send(socket, <<0::24, 4, 0, 0::32>>)

  # open sockets of this VM to the port of the other service
  defp connections, do: Enum.count(Port.list(), &match?({:ok, {_, @port}}, :inet.peername(&1)))

  defp eventually(check, attempts \\ 100) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
