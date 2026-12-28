defmodule Guard.ConnectionsTest do
  @moduledoc """
  What a caller gets when another service refuses, drops the connection or is slow, and that
  nothing of a connection stays behind. No answer never counts as an answer.
  """

  use Guard.RepoCase, async: false

  import Support.Wire, only: [int: 2, message: 2, string: 2]

  alias Guard.Api
  alias Support.Neighbour

  @org_id "00000000-0000-4000-8000-000000000002"

  describe "a service that" do
    test "can't be reached" do
      in_time(20, fn -> without_answer("127.0.0.1:1") end)
    end

    test "closes the connection" do
      in_time(20, fn -> without_answer(service(&:gen_tcp.close/1)) end)
    end

    test "resets the connection" do
      reset = fn socket ->
        :inet.setopts(socket, linger: {true, 0})
        :gen_tcp.close(socket)
      end

      in_time(20, fn -> without_answer(service(reset)) end)
    end

    test "closes the connection when the request arrives" do
      closing = fn socket ->
        empty_settings = <<0::24, 4, 0, 0::32>>
        :ok = :gen_tcp.send(socket, empty_settings)
        {:ok, "PRI * HTTP/2.0" <> _} = :gen_tcp.recv(socket, 24)
        read_until_headers(socket)
        :gen_tcp.close(socket)
      end

      in_time(20, fn -> without_answer(service(closing)) end)
    end

    test "answers after 6 seconds" do
      Neighbour.replace(:projecthub_grpc_endpoint, fn _, _ ->
        Process.sleep(6_000)
        {:ok, [message(1, message(6, "")), message(3, message(1, string(2, "p")))]}
      end)

      assert Api.Project.user_has_any_project?("u")
    end
  end

  describe "no connection is left" do
    setup do
      replace_all(fn
        "InternalApi.Encryptor.Encryptor" <> _, _ -> {:ok, string(1, "x")}
        "InternalApi.RBAC.RBAC/ListAccessibleOrgs", _ -> {:ok, string(1, @org_id)}
        "InternalApi.Projecthub" <> _, _ -> {:ok, message(1, message(6, int(1, 2)))}
        "InternalApi.Organization" <> _, _ -> {:ok, message(1, "")}
        _, _ -> {:error, 5, "no"}
      end)

      {:ok, before: MapSet.new(connections())}
    end

    test "after the caller ended", %{before: before} do
      for _ <- 1..5 do
        1..8 |> Enum.map(fn _ -> Task.async(&call_all/0) end) |> Task.await_many(20_000)
      end

      assert left(before) == []
    end

    test "when the caller is killed at any moment of a call", %{before: before} do
      for delay <- 0..199 do
        caller = spawn(fn -> Api.Rbac.list_accessible_org_ids("u") end)
        Process.sleep(rem(delay, 12))
        Process.exit(caller, :kill)
      end

      assert left(before) == []
    end
  end

  # The end of a connection must not reach a caller that goes on.
  test "a call leaves the process of the caller as it was" do
    replace_all(fn _, _ -> {:error, 5, "no"} end)

    task =
      Task.async(fn ->
        before = Process.info(self(), [:links, :trap_exit])
        call_all()
        Process.sleep(200)
        {before, Process.info(self(), [:links, :trap_exit])}
      end)

    assert {unchanged, unchanged} = Task.await(task, 20_000)
  end

  # Every client, with the result that means "no answer"
  defp without_answer(endpoint) do
    replace_all(endpoint)

    [
      fn -> assert catch_error(Api.Organization.fetch(@org_id)) end,
      fn -> assert catch_error(Api.Organization.list()) end,
      fn -> assert catch_error(Api.Rbac.list_accessible_org_ids("u")) end,
      fn -> assert catch_error(Api.Rbac.list_user_permissions("u", @org_id)) end,
      fn -> assert no_answer?(fn -> Api.Project.destroy_all_projects_by_org_id(@org_id) end) end,
      fn ->
        assert no_answer?(fn -> Guard.FeatureHubProvider.provide_features(@org_id, []) end)
      end,
      fn -> assert no_answer?(fn -> Guard.GRPCEncryptor.encrypt("a", "b", url: endpoint) end) end,
      fn -> assert no_answer?(fn -> Guard.GRPCEncryptor.decrypt("a", "b", url: endpoint) end) end,
      fn ->
        assert Guard.Models.InstanceConfig.fetch_github_app_config() == {:error, :not_found}
      end
    ]
    |> Enum.map(&Task.async/1)
    |> Task.await_many(30_000)
  end

  defp no_answer?(call) do
    match?({:error, _}, call.())
  rescue
    _ -> true
  end

  defp call_all do
    Api.Organization.fetch(@org_id)
    Api.Project.user_has_any_project?("u")
    Api.Okta.fetch_for_org(@org_id)
    Api.Rbac.list_accessible_org_ids("u")
    Guard.FeatureHubProvider.provide_features(@org_id, [])
    url = Application.fetch_env!(:guard, :okta_grpc_endpoint)
    Guard.GRPCEncryptor.encrypt("a", "b", url: url)
  rescue
    MatchError -> :no_answer
  end

  @endpoints [
    :feature_api_endpoint,
    :groups_grpc_endpoint,
    :instance_config_grpc_endpoint,
    :okta_grpc_endpoint,
    :organization_grpc_endpoint,
    :projecthub_grpc_endpoint,
    :rbac_grpc_endpoint
  ]

  defp replace_all(service) do
    Neighbour.replace(@endpoints, service)
    Cachex.clear(:config_cache)
    on_exit(fn -> Cachex.clear(:config_cache) end)
  end

  # Open sockets to the other service. It runs in the same VM, so only the calling side counts.
  defp connections do
    [_, port] = Application.fetch_env!(:guard, :okta_grpc_endpoint) |> String.split(":")
    port = String.to_integer(port)
    for socket <- Port.list(), {:ok, {_, ^port}} <- [:inet.peername(socket)], do: socket
  end

  # What is left after some time, with the process that owns it
  defp left(before, attempts \\ 100) do
    case Enum.reject(connections(), &(&1 in before)) do
      [] ->
        []

      _ when attempts > 0 ->
        Process.sleep(50)
        left(before, attempts - 1)

      sockets ->
        for socket <- sockets, {:connected, owner} <- [Port.info(socket, :connected)] do
          Process.info(owner, [:dictionary, :current_stacktrace, :message_queue_len])
        end
    end
  end

  # Accepts connections, and handles each of them with the function.
  defp service(fun) do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, backlog: 100])
    {:ok, port} = :inet.port(listener)
    start_supervised!({Task, fn -> accept(listener, fun) end})
    "127.0.0.1:#{port}"
  end

  defp accept(listener, fun) do
    {:ok, socket} = :gen_tcp.accept(listener)

    handler =
      spawn(fn ->
        receive do
          :start -> fun.(socket)
        end
      end)

    :ok = :gen_tcp.controlling_process(socket, handler)
    send(handler, :start)
    accept(listener, fun)
  end

  # A request starts with a headers frame, which is type 1.
  defp read_until_headers(socket) do
    {:ok, <<size::24, type, _flags, _stream::32>>} = :gen_tcp.recv(socket, 9)
    if size > 0, do: {:ok, _} = :gen_tcp.recv(socket, size)
    if type != 1, do: read_until_headers(socket)
  end

  defp in_time(seconds, function) do
    {time, _result} = :timer.tc(function)
    assert time < seconds * 1_000_000
  end
end
