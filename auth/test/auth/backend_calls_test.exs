defmodule Auth.BackendCallsTest do
  @moduledoc """
  Calls to the services behind this one: their connections, their errors, and what is cached.
  """

  use ExUnit.Case

  alias InternalApi.Auth.AuthenticateRequest
  alias InternalApi.Auth.Authentication.Stub
  alias InternalApi.Auth.AuthenticateResponse
  alias InternalApi.Feature.ListOrganizationFeaturesResponse

  @backend "localhost:50051"
  @port 50_051

  setup do
    test = self()

    FunRegistry.set!(Fake.AuthenticationService, :authenticate, fn req, _ ->
      send(test, {:called, req.token})

      case req.token do
        "denied" -> raise GRPC.RPCError, status: :permission_denied, message: "no"
        "crash" -> raise "crash"
        "valid" <> _ -> %AuthenticateResponse{authenticated: true, user_id: "user"}
        _ -> %AuthenticateResponse{authenticated: false}
      end
    end)

    Cachex.reset(:grpc_api_cache)
    on_exit(fn -> Application.put_env(:auth, :feature_grpc_endpoint, @backend) end)
    :ok
  end

  describe "connections" do
    test "are closed after each call" do
      1..20
      |> Task.async_stream(fn i -> assert {:ok, %{authenticated: true}} = call("valid#{i}") end)
      |> Stream.run()

      assert eventually(fn -> open_connections() == 0 end)
    end

    test "are closed after an error" do
      for token <- ["denied", "crash"], do: assert({:error, _} = call(token))
      assert eventually(fn -> open_connections() == 0 end)
    end
  end

  describe "errors" do
    test "of the backend keep their status and text" do
      assert {:error, %GRPC.RPCError{status: 7, message: "no"}} = call("denied")
      assert {:error, %GRPC.RPCError{status: 2}} = call("crash")
    end

    test "a backend that nobody answers for is given up after five seconds" do
      {time, results} =
        :timer.tc(fn ->
          ["localhost:1", "192.0.2.1:50051", "no-such-host.invalid:50051"]
          |> Enum.map(&Task.async(fn -> call("valid", &1) end))
          |> Task.await_many(10_000)
        end)

      assert results == List.duplicate({:error, {:timeout, 5_000}}, 3)
      assert_in_delta time, 5_000_000, 500_000
    end

    test "the feature service gets half a second, and five seconds to connect" do
      FunRegistry.set!(Fake.FeatureService, :list_organization_features, fn req, _ ->
        if req.org_id == "slow", do: Process.sleep(:infinity)
        %ListOrganizationFeaturesResponse{}
      end)

      assert {:ok, %ListOrganizationFeaturesResponse{}} = features("org")

      {time, result} = :timer.tc(fn -> features("slow") end)
      assert {:error, %GRPC.RPCError{status: 4}} = result
      assert_in_delta time, 600_000, 250_000

      Application.put_env(:auth, :feature_grpc_endpoint, "localhost:1")
      {time, result} = :timer.tc(fn -> features("org") end)
      assert result == {:error, :timeout}
      assert_in_delta time, 5_000_000, 500_000

      assert eventually(fn -> open_connections() == 0 end)
    end
  end

  describe "cache" do
    test "an accepted login is asked for once, a refused one every time" do
      for _ <- 1..3 do
        assert {:ok, %{id: "user"}} = Auth.authenticate_based_on_token("valid")
        assert {:error, :unauthenticated} = Auth.authenticate_based_on_token("wrong")
      end

      assert Enum.sort(calls()) == ["valid", "wrong", "wrong", "wrong"]
    end

    test "an accepted login is kept for five minutes" do
      Auth.authenticate_based_on_token("valid")
      {:ok, left} = Cachex.ttl(:grpc_api_cache, "authentication-based-on-token-valid")
      assert_in_delta left, :timer.minutes(5), 1_000
    end

    test "an error of the backend is not kept" do
      for _ <- 1..2 do
        assert {:error, %Cachex.ExecutionError{}} = Auth.authenticate_based_on_token("denied")
      end

      assert calls() == ["denied", "denied"]
    end
  end

  defp call(token, endpoint \\ @backend) do
    request = %AuthenticateRequest{token: token}
    Auth.GrpcClient.call(Stub, endpoint, :authenticate, request, timeout: 30_000)
  end

  # In a process of its own, as the cache does it.
  defp features(org_id) do
    fn -> Auth.FeatureClient.list_organization_features(org_id) end
    |> Task.async()
    |> Task.await(10_000)
  end

  defp calls do
    receive do
      {:called, token} -> [token | calls()]
    after
      0 -> []
    end
  end

  defp open_connections do
    Enum.count(Port.list(), &match?({:ok, {_, @port}}, :inet.peername(&1)))
  end

  defp eventually(check, attempts \\ 40) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
