defmodule Rbac.ServiceCallsTest do
  @moduledoc """
  Calls to other services: what they return when the other side misbehaves, and that nothing of
  a connection stays behind.
  """

  use ExUnit.Case

  alias InternalApi.Organization
  alias InternalApi.Projecthub
  alias InternalApi.ResponseStatus
  alias InternalApi.User
  alias Rbac.Api

  @port 50_052

  setup do
    names = [:user_api_grpc_endpoint, :projecthub_grpc_endpoint, :organization_grpc_endpoint]
    endpoints = Enum.map(names, &{&1, Application.fetch_env!(:rbac, &1)})
    on_exit(fn -> Application.put_all_env(rbac: endpoints) end)

    assert eventually(fn -> connections() == 0 end)
    {:ok, use_endpoint: fn new -> Application.put_all_env(rbac: Enum.map(names, &{&1, new})) end}
  end

  test "answers of the other service" do
    ok = %ResponseStatus{code: :OK}
    organization = %Organization.Organization{org_id: "o", owner_id: "u"}
    answer = %Organization.DescribeResponse{status: ok, organization: organization}
    GrpcMock.stub(OrganizationMock, :describe, fn %{org_id: "o"}, _ -> answer end)
    assert Api.Organization.get("o") == {:ok, organization}

    user = %User.DescribeResponse{status: ok, user_id: "u"}
    GrpcMock.stub(UserMock, :describe, fn %{user_id: "u"}, _ -> user end)
    assert Api.User.get("u") == {:ok, user}

    users = %User.SearchUsersResponse{users: [%User.User{id: "u"}]}
    GrpcMock.stub(UserMock, :search_users, fn %{query: "q", limit: 50}, _ -> users end)
    assert Api.User.search("q") == {:ok, users}

    # Handling the event fails, and the queue repeats it.
    refused = %{answer | status: %ResponseStatus{code: :BAD_PARAM}}
    GrpcMock.stub(OrganizationMock, :describe, fn _, _ -> refused end)
    assert_raise CaseClauseError, fn -> Api.Organization.get("o") end

    refused = %{user | status: %ResponseStatus{code: :BAD_PARAM}}
    GrpcMock.stub(UserMock, :describe, fn _, _ -> refused end)
    assert Api.User.get("u") == {:error, "Failed to find the user u"}
  end

  test "a service that closes the connection instead of an answer", %{use_endpoint: endpoint} do
    endpoint.("localhost:#{closing_service()}")
    started = System.monotonic_time(:millisecond)

    assert Api.Organization.get("o") == {:error, :not_found}
    assert Api.Project.list_by_org_id("o") == {:error, "Failed to retrieve projects for org o"}
    assert Api.User.get("u") == {:error, "Failed to find the user u"}
    assert Api.User.get_many(["u"]) == {:error, "Failed to find the users [\"u\"]"}
    assert Api.User.search("q") == {:error, "Failed to search for users with query q"}

    assert System.monotonic_time(:millisecond) - started < 5_000
  end

  test "a service that can't be reached", %{use_endpoint: endpoint} do
    endpoint.("localhost:1")

    calls = [
      fn -> Api.Project.list_by_org_id("o") end,
      fn -> assert_raise MatchError, fn -> Api.Organization.get("o") end end,
      fn -> assert_raise MatchError, fn -> Api.User.get("u") end end,
      fn -> assert_raise MatchError, fn -> Api.User.get_many(["u"]) end end,
      fn -> assert_raise MatchError, fn -> Api.User.search("q") end end
    ]

    [projects | _] = calls |> Enum.map(&Task.async/1) |> Task.await_many(10_000)
    assert projects == {:error, :timeout}
  end

  test "no connection is left after the caller ended" do
    GrpcMock.stub(ProjecthubMock, :list, fn _, _ ->
      %Projecthub.ListResponse{
        metadata: %Projecthub.ResponseMeta{status: %Projecthub.ResponseMeta.Status{code: :OK}}
      }
    end)

    GrpcMock.stub(UserMock, :describe_many, fn _, _ ->
      raise GRPC.RPCError, status: :unavailable, message: "down"
    end)

    before = length(Process.list())

    for _ <- 1..10 do
      1..5
      |> Enum.flat_map(fn _ ->
        [
          Task.async(fn -> Api.Project.list_by_org_id("o") end),
          Task.async(fn -> Api.User.get_many(["u"]) end)
        ]
      end)
      |> Task.await_many(10_000)
    end

    assert eventually(fn -> connections() == 0 end)
    assert eventually(fn -> length(Process.list()) <= before + 5 end)
  end

  # The connection must not depend on the end of the process that made the call.
  test "no connection is left while the caller lives on" do
    GrpcMock.stub(OrganizationMock, :describe, fn _, _ ->
      raise GRPC.RPCError, status: :not_found, message: "no"
    end)

    for _ <- 1..20, do: assert(Api.Organization.get("o") == {:error, :not_found})
    assert eventually(fn -> connections() == 0 end)
  end

  test "no connection is left when the caller is killed at any moment of a call" do
    GrpcMock.stub(UserMock, :describe_many, fn _, _ ->
      Process.sleep(5)
      %User.DescribeManyResponse{}
    end)

    for delay <- 0..199 do
      caller = spawn(fn -> Api.User.get_many(["u"]) end)
      Process.sleep(rem(delay, 12))
      Process.exit(caller, :kill)
    end

    assert eventually(fn -> connections() == 0 end)
  end

  # Open sockets to the other service. It runs in the same VM, so only the calling side counts.
  defp connections do
    Enum.count(Port.list(), &match?({:ok, {_, @port}}, :inet.peername(&1)))
  end

  # Accepts connections, and closes each one when a request arrives.
  defp closing_service do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listener)
    start_supervised!({Task, fn -> accept_and_close(listener) end})
    port
  end

  defp accept_and_close(listener) do
    {:ok, socket} = :gen_tcp.accept(listener)
    empty_settings = <<0::24, 4, 0, 0::32>>
    :ok = :gen_tcp.send(socket, empty_settings)
    {:ok, "PRI * HTTP/2.0" <> _} = :gen_tcp.recv(socket, 24)
    read_until_headers(socket)
    :gen_tcp.close(socket)
    accept_and_close(listener)
  end

  # A request starts with a headers frame, which is type 1.
  defp read_until_headers(socket) do
    {:ok, <<size::24, type, _flags, _stream::32>>} = :gen_tcp.recv(socket, 9)
    if size > 0, do: {:ok, _} = :gen_tcp.recv(socket, size)
    if type != 1, do: read_until_headers(socket)
  end

  defp eventually(check, attempts \\ 60) do
    cond do
      check.() -> true
      attempts == 0 -> false
      true -> Process.sleep(50) && eventually(check, attempts - 1)
    end
  end
end
