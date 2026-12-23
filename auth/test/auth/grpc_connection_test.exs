defmodule Auth.GrpcConnectionTest do
  @moduledoc """
  Each call opens a connection of its own, and nothing of it stays behind.
  """

  use ExUnit.Case

  alias Auth.GrpcConnection
  alias InternalApi.Auth.{AuthenticateRequest, AuthenticateResponse, Authentication}
  alias InternalApi.Feature.ListOrganizationFeaturesResponse

  @backend "localhost:50051"
  @port 50_051

  setup do
    Cachex.reset(:grpc_api_cache)
    assert eventually(fn -> left_behind() == {0, 0} end)
    :ok
  end

  test "nothing is left after calls that succeed and calls that fail" do
    FunRegistry.set!(Fake.AuthenticationService, :authenticate, fn
      %{token: "valid"}, _ -> %AuthenticateResponse{authenticated: true}
      _, _ -> raise GRPC.RPCError, status: :permission_denied, message: "no"
    end)

    processes = length(Process.list())
    stored = stored()

    for token <- ["valid", "wrong"], _ <- 1..25 do
      request = %AuthenticateRequest{token: token}
      Auth.GrpcClient.call(Authentication.Stub, @backend, :authenticate, request, timeout: 1_000)
    end

    assert eventually(fn -> left_behind() == {0, 0} end)
    assert eventually(fn -> length(Process.list()) <= processes + 5 end)
    assert stored() == stored
  end

  test "nothing is left when the backend can't be reached" do
    assert {:error, :timeout} =
             GrpcConnection.with_channel("localhost:1", fn _ -> flunk("not connected") end)

    assert eventually(fn -> left_behind() == {0, 0} end)
  end

  test "nothing is left when a call takes too long" do
    test = self()
    stored = stored()

    call = fn ->
      GrpcConnection.with_channel(@backend, fn _channel ->
        send(test, {:connected, left_behind()})
        Process.sleep(:infinity)
      end)
    end

    assert Wormhole.capture(call, timeout: 500) == {:error, {:timeout, 500}}
    assert_received {:connected, {1, 1}}
    assert eventually(fn -> left_behind() == {0, 0} end)
    assert stored() == stored
  end

  test "no connection is left when the caller is killed" do
    test = self()

    caller =
      spawn(fn ->
        GrpcConnection.with_channel(@backend, fn _channel ->
          send(test, :connected)
          Process.sleep(:infinity)
        end)
      end)

    assert_receive :connected, 5_000
    Process.exit(caller, :kill)
    assert eventually(fn -> left_behind() == {0, 0} end)
  end

  test "an exception in the call reaches the caller, and nothing is left" do
    assert_raise RuntimeError, "in the call", fn ->
      GrpcConnection.with_channel(@backend, fn _channel -> raise "in the call" end)
    end

    assert eventually(fn -> left_behind() == {0, 0} end)
  end

  test "features are asked for again after a connection that crashed" do
    test = self()

    FunRegistry.set!(Fake.FeatureService, :list_organization_features, fn _, _ ->
      send(test, :called)
      Process.sleep(200)
      %ListOrganizationFeaturesResponse{}
    end)

    asking = Task.async(fn -> Auth.FeatureHubProvider.provide_features("org") end)
    assert_receive :called, 5_000
    Enum.each(connections(), &GenServer.cast(&1, :a_message_that_nobody_knows))

    assert {:error, _} = Task.await(asking, 1_000)
    assert Auth.FeatureHubProvider.provide_features("org") == {:ok, []}
  end

  # processes that hold a connection, and open sockets to the backend
  defp left_behind do
    {length(connections()),
     Enum.count(Port.list(), &match?({:ok, {_, @port}}, :inet.peername(&1)))}
  end

  # what a connection stores outside of its process
  defp stored do
    Enum.count(:persistent_term.get(), &match?({{GRPC.Client.Connection, _, _}, _}, &1))
  end

  defp connections do
    Enum.filter(Process.list(), fn pid ->
      with {:dictionary, dictionary} <- Process.info(pid, :dictionary) do
        dictionary[:"$initial_call"] == {GRPC.Client.Connection, :init, 1}
      end
    end)
  end

  defp eventually(check, attempts \\ 40) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
