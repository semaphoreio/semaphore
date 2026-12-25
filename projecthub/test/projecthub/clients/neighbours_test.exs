defmodule Projecthub.Clients.NeighboursTest do
  @moduledoc """
  What the clients answer when a service can't be reached, hangs up, is late or refuses.
  """
  use Projecthub.DataCase

  import ExUnit.CaptureLog

  alias InternalApi.Repository.{DescribeManyResponse, Repository}
  alias Projecthub.Models.{Organization, PeriodicTask, Scheduler, User}
  alias Projecthub.{Analysis, Artifact, Cache, FeatureHubClient, RbacClient, RepositoryHubClient}
  alias Support.RawService

  @endpoints [
    :repositoryhub_grpc_endpoint,
    :repohub_grpc_endpoint,
    :feature_grpc_endpoint,
    :rbac_grpc_endpoint,
    :periodic_scheduler_grpc_endpoint,
    :user_grpc_endpoint,
    :organization_grpc_endpoint,
    :artifacthub_grpc_endpoint,
    :cache_grpc_endpoint
  ]

  # These give the error to their caller
  @returning [
    {"repository hub", quote(do: RepositoryHubClient.describe_many(%{project_ids: ["p"]}))},
    {"feature hub", quote(do: FeatureHubClient.list_organization_features(%{org_id: "o"}))},
    {"tasks", quote(do: PeriodicTask.GRPC.list("p"))}
  ]

  # These raise, or log the error and return nil, once there was a connection
  @raising [
    {"analysis", quote(do: Analysis.run(%{id: "r"}))},
    {"cache", quote(do: Cache.create_for_project("p"))},
    {"organizations", quote(do: Organization.find("o"))},
    {"roles", quote(do: RbacClient.assign_role("u", "o", "p", "Admin"))},
    {"users", quote(do: User.find("u"))}
  ]

  @logging [
    {"artifact, create", quote(do: Artifact.create_for_project("p"))},
    {"artifact, destroy", quote(do: Artifact.destroy("a", "p"))},
    {"cache, destroy", quote(do: Cache.destroy("c", "p"))}
  ]

  describe "a service that refuses connections" do
    test "is tried for five seconds" do
      use_everywhere(RawService.closed_address())

      calls =
        for {name, call} <-
              returning() ++ raising() ++ logging() ++ [{"schedulers", fn -> Scheduler.list(%{id: "p"}) end}] do
          {name, Task.async(fn -> timed(call) end)}
        end

      results = Map.new(calls, fn {name, task} -> {name, Task.await(task, 20_000)} end)

      for {name, {time, _result}} <- results, do: assert({name, true} == {name, time in 4_500..7_000})

      for {name, _call} <- returning(), do: assert({_time, {:returned, {:error, :timeout}}} = results[name])

      for {name, _call} <- raising() ++ logging() ++ [{"schedulers", nil}] do
        assert {^name, {_time, {:raised, _error}}} = {name, results[name]}
      end
    end

    test "gets the call when it starts in the meantime" do
      "127.0.0.1:" <> port = address = RawService.closed_address()
      use_everywhere(address)

      log =
        capture_log(fn ->
          call = Task.async(fn -> RepositoryHubClient.describe_many(%{project_ids: ["p"]}) end)
          Process.sleep(1_500)
          RawService.start(fn "DescribeMany", _request -> {:ok, repositories(["r"])} end, String.to_integer(port))

          assert {:ok, %{repositories: [%{id: "r"}]}} = Task.await(call, 10_000)
        end)

      refute log =~ "[error]"
      refute log =~ "error["
    end
  end

  describe "a service that ends the connection instead of answering" do
    setup do
      use_everywhere(RawService.start(fn _name, _request -> :close end))
    end

    # Callers show the text to users, so there has to be one
    test "gives an error with a text" do
      for {name, call} <- returning() ++ [{"schedulers", fn -> Scheduler.list(%{id: "p"}) end}] do
        assert {^name, {:returned, {:error, %GRPC.RPCError{message: text}}}} = {name, run(call)}
        assert {name, true} == {name, String.contains?(text, "closed")}
      end

      for {name, call} <- raising(), do: assert({^name, {:raised, _error}} = {name, run(call)})
      for {name, call} <- logging(), do: assert({name, {:returned, nil}} == {name, run(call)})
    end

    test "is not called again" do
      assert {:error, _error} = RepositoryHubClient.describe_many(%{project_ids: ["p"]})

      assert_receive {:request, "DescribeMany", _request, _headers}
      refute_receive {:request, _name, _request, _headers}, 1_000
    end
  end

  describe "a service that drops the connection at any moment" do
    # The moment decides what the library reports, so it takes many calls to see all of it
    test "is never waited for until the time is over" do
      use_everywhere(RawService.dropping_address(1_500))

      for _round <- 1..20 do
        1..40
        |> Enum.map(fn _ -> Task.async(fn -> timed(fn -> describe_many(timeout: 12_000) end) end) end)
        |> Task.await_many(30_000)
        |> Enum.each(fn {time, result} ->
          assert {:returned, {:error, _reason}} = result
          assert time < 11_000
        end)
      end
    end
  end

  describe "a service that answers with an error" do
    test "has its status and its text passed on" do
      for {status, sent, text} <- [
            {5, "not found", "not found"},
            {9, "Not possible%2C sorry: é", "Not possible, sorry: é"},
            {13, "internal", "internal"},
            {14, "busy", "busy"},
            {4, "late", "late"}
          ] do
        use_everywhere(RawService.start(fn _name, _request -> {:error, status, sent} end))

        for {name, call} <- returning() ++ [{"schedulers", fn -> Scheduler.list(%{id: "p"}) end}] do
          assert {name, {:returned, {:error, %GRPC.RPCError{status: status, message: text}}}} == {name, run(call)}
        end

        for {name, call} <- raising(), do: assert({^name, {:raised, _error}} = {name, run(call)})
        for {name, call} <- logging(), do: assert({name, {:returned, nil}} == {name, run(call)})
      end
    end
  end

  describe "a service that takes the call and doesn't answer" do
    test "is given up after the time limit" do
      use_everywhere(RawService.start(fn _name, _request -> :silence end))

      assert {time, {:returned, {:error, %GRPC.RPCError{status: 4}}}} =
               timed(fn -> RepositoryHubClient.describe_many(%{project_ids: ["p"]}, timeout: 500) end)

      assert time in 450..3_000
    end

    test "can answer late" do
      use_everywhere(RawService.start(fn _name, _request -> {:wait, 1_000, {:ok, repositories(["r"])}} end))

      assert {:ok, %{repositories: [%{id: "r"}]}} = RepositoryHubClient.describe_many(%{project_ids: ["p"]})
    end
  end

  describe "a connection" do
    test "ends with the process that made the call" do
      use_everywhere(RawService.start(fn _name, _request -> {:ok, repositories(["r"])} end))

      {:ok, caller} = Task.start(fn -> RepositoryHubClient.describe_many(%{project_ids: ["p"]}) end)
      monitor = Process.monitor(caller)

      assert_receive {:DOWN, ^monitor, :process, ^caller, :normal}, 5_000
      assert_receive :disconnected, 5_000
    end

    test "ends when the process that waits for an answer is killed" do
      use_everywhere(RawService.start(fn _name, _request -> :silence end))

      {:ok, caller} = Task.start(fn -> RepositoryHubClient.describe_many(%{project_ids: ["p"]}) end)
      assert_receive {:request, "DescribeMany", _request, _headers}, 5_000
      refute_received :disconnected

      Process.exit(caller, :kill)
      assert_receive :disconnected, 5_000
    end

    test "leaves no process behind when callers are killed at any moment" do
      use_everywhere(RawService.start(fn _name, _request -> {:ok, repositories(["r"])} end))
      assert {:ok, _response} = describe_many([])
      before = Process.list()

      for _round <- 1..25 do
        callers = for _ <- 1..20, do: spawn(fn -> describe_many([]) end)

        Enum.each(callers, fn caller ->
          Process.sleep(:rand.uniform(2) - 1)
          Process.exit(caller, :kill)
        end)
      end

      assert eventually(fn -> connection_processes() -- before == [] end)
    end

    test "doesn't keep its local port in use after the call" do
      address = RawService.start(fn _name, _request -> :silence end)
      use_everywhere(address)

      for _call <- 1..5 do
        assert {:error, %GRPC.RPCError{status: 4}} = describe_many(timeout: 50)
        assert_receive :disconnected, 5_000
      end

      assert ports_in_time_wait(address) == []
    end

    test "doesn't change how the caller handles exits, and leaves no process linked to it" do
      use_everywhere(RawService.start(fn _name, _request -> {:ok, repositories(["r"])} end))
      {:links, links} = Process.info(self(), :links)

      assert {:ok, _response} = RepositoryHubClient.describe_many(%{project_ids: ["p"]})
      Process.sleep(100)
      assert Process.info(self(), :links) == {:links, links}
      assert Process.info(self(), :trap_exit) == {:trap_exit, false}
    end
  end

  describe "the request id" do
    setup do
      use_everywhere(RawService.start(fn _name, _request -> {:ok, repositories(["r"])} end))
    end

    test "is passed on" do
      Logger.metadata(request_id: "abc")
      assert {:ok, _response} = RepositoryHubClient.describe_many(%{project_ids: ["p"]})

      assert_receive {:request, "DescribeMany", _request, %{"x-semaphore-request-id" => "abc"}}
      assert Logger.metadata()[:request_id] == "abc"
    end

    test "is made up for each call if there is none" do
      Logger.reset_metadata()
      assert {:ok, _response} = RepositoryHubClient.describe_many(%{project_ids: ["p"]})
      assert {:ok, _response} = RepositoryHubClient.describe_many(%{project_ids: ["p"]})

      assert_receive {:request, "DescribeMany", _request, %{"x-semaphore-request-id" => first}}
      assert_receive {:request, "DescribeMany", _request, %{"x-semaphore-request-id" => second}}
      assert first =~ ~r/\A[0-9a-f]{12}\z/
      assert second =~ ~r/\A[0-9a-f]{12}\z/
      assert first != second
      assert Logger.metadata()[:request_id] == nil
    end
  end

  defp describe_many(opts), do: RepositoryHubClient.describe_many(%{project_ids: ["p"]}, opts)

  # The owner of a connection, and the processes of the adapter
  defp connection_processes do
    Enum.filter(Process.list(), fn pid ->
      case Process.info(pid, [:dictionary, :current_stacktrace]) do
        nil -> false
        info -> inspect(info) =~ ~r/Projecthub\.Grpc(Connection|Adapter)|Adapters\.Mint/
      end
    end)
  end

  # The local ports that a connection to this address held, and that can't be used for a minute
  defp ports_in_time_wait("127.0.0.1:" <> port) do
    port = port |> String.to_integer() |> Integer.to_string(16) |> String.pad_leading(4, "0")

    for line <- "/proc/net/tcp" |> File.read!() |> String.split("\n"),
        [_number, local, remote, "06" | _rest] <- [String.split(line)],
        String.ends_with?(remote, ":" <> port),
        do: local
  end

  defp eventually(condition, attempts \\ 50) do
    cond do
      condition.() -> true
      attempts == 0 -> false
      true -> Process.sleep(100) && eventually(condition, attempts - 1)
    end
  end

  defp use_everywhere(address), do: Enum.each(@endpoints, &RawService.use_address(&1, address))

  defp repositories(ids),
    do: DescribeManyResponse.encode(%DescribeManyResponse{repositories: Enum.map(ids, &%Repository{id: &1})})

  for {name, calls} <- [returning: @returning, raising: @raising, logging: @logging] do
    defp unquote(name)(), do: unquote(for {title, call} <- calls, do: {title, quote(do: fn -> unquote(call) end)})
  end

  defp timed(call) do
    start = System.monotonic_time(:millisecond)
    result = run(call)
    {System.monotonic_time(:millisecond) - start, result}
  end

  defp run(call) do
    {:returned, call.()}
  rescue
    error -> {:raised, error}
  end
end
