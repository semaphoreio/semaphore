defmodule BranchHub.Reporting.Test do
  @moduledoc """
  What the service tells others about its work: metrics, log lines and error reports.
  """

  use BranchHub.RepoCase

  import BranchHub.Wire
  import ExUnit.CaptureLog

  alias BranchHub.Model.Branches

  @project "11111111-1111-4111-8111-111111111111"
  @repository "99999999-9999-4999-8999-999999999999"

  describe "metrics" do
    setup do
      {:ok, socket} = :gen_udp.open(8125, [:binary, active: false, reuseaddr: true])
      on_exit(fn -> :gen_udp.close(socket) end)
      {:ok, socket: socket}
    end

    test "each call counts once and reports its duration in milliseconds", %{socket: socket} do
      for {method, name} <- [
            {"Describe", "describe"},
            {"List", "list"},
            {"FindOrCreate", "find_or_create"},
            {"Archive", "archive"}
          ] do
        call(method, string(1, "nope"))
        prefix = "tagged.branch_hub.dev.no_tag.no_tag.no_tag.Branch.#{name}:"

        assert [prefix <> "1|c", prefix <> "N|ms"] == packets(socket, 2)
      end
    end

    test "filter reports nothing", %{socket: socket} do
      call("Filter", "")
      assert {:error, :timeout} = :gen_udp.recv(socket, 0, 200)
    end
  end

  describe "log" do
    test "a stored branch is printed with all its fields" do
      log = capture_log(fn -> call("FindOrCreate", new_branch("master")) end)

      assert log =~ "[info]"
      assert log =~ "Branch persisted: {:ok, %BranchHub.Model.Branches{"

      for field <- [
            ~s(name: "master"),
            ~s(display_name: "master"),
            ~s(project_id: "#{@project}"),
            ~s(ref_type: "branch"),
            "archived_at: nil",
            "pull_request_number: nil",
            "pull_request_name: nil",
            "pull_request_mergeable: nil",
            "used_at: ~U[",
            "inserted_at: ~N[",
            "updated_at: ~N["
          ] do
        assert log =~ field
      end
    end

    test "a branch that was refused is printed too" do
      log = capture_log(fn -> call("FindOrCreate", new_branch("   ")) end)

      assert log =~ "Branch persisted: {:error, #Ecto.Changeset<action: :insert"
    end

    test "a burst of lines is written completely" do
      {:ok, handler} = :logger.get_handler_config(:default)
      refute handler.config.burst_limit_enable
    end
  end

  describe "error reports" do
    setup do
      before = Application.get_all_env(:sentry)
      port = BranchHub.FakeEndpoint.start(self())

      Application.put_env(:sentry, :dsn, "http://public:secret@127.0.0.1:#{port}/1")
      Application.put_env(:sentry, :environment_name, "prod")
      on_exit(fn -> Application.put_all_env(sentry: before) end)
    end

    test "an exception in a call is reported once, and the caller gets no details" do
      capture_log(fn ->
        assert %{status: "2", message: message} =
                 call("FindOrCreate", new_branch("x") <> int(5, 7))

        refute message =~ "FunctionClauseError"
      end)

      report = report()
      assert report =~ "FunctionClauseError"
      assert report =~ "Elixir.BranchHub.Server"
      assert report =~ ~s("environment":"prod")
      refute_receive {:http_request, _, _}, 300
    end

    test "a crash of a process that nobody watches is reported" do
      capture_log(fn ->
        spawn(fn -> raise "nobody rescues this" end)
        assert report() =~ "nobody rescues this"
      end)
    end

    test "a refused request is not reported" do
      call("Describe", string(1, "nope"))
      refute_receive {:http_request, _, _}, 300
    end
  end

  test "a call uses as many queries as before" do
    owner = self()
    handler = "query-count"

    :telemetry.attach(
      handler,
      [:branch_hub, :repo, :query],
      fn _event, _times, query, _config -> send(owner, {:query, query.query}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    call("FindOrCreate", new_branch("master"))
    assert ["INSERT INTO" <> _] = queries()

    call("FindOrCreate", new_branch("master"))
    assert ["INSERT INTO" <> _] = queries()

    [%Branches{id: id}] = Repo.all(Branches)
    queries()

    call("Describe", string(1, id))
    assert ["SELECT" <> _] = queries()

    call("List", string(1, @project))
    assert ["SELECT count" <> _, "SELECT" <> _] = queries()

    call("Archive", string(1, id))
    assert ["UPDATE" <> _, "SELECT" <> _] = queries()
  end

  # Helpers

  defp new_branch(name) do
    string(1, @project) <> string(2, @repository) <> string(3, name) <> string(4, name)
  end

  defp packets(socket, count) do
    packets =
      for _ <- 1..count do
        {:ok, {_address, _port, packet}} = :gen_udp.recv(socket, 0, 2_000)
        String.replace(packet, ~r/:\d+\|ms/, ":N|ms")
      end

    Enum.sort(packets)
  end

  defp queries do
    receive do
      {:query, query} -> [query | queries()]
    after
      0 -> []
    end
  end

  defp report do
    assert_receive {:http_request, head, body}, 5_000
    assert head =~ "POST /api/1/"
    if head =~ ~r/content-encoding: *gzip/i, do: :zlib.gunzip(body), else: unpack(body)
  end

  defp unpack(body) do
    body |> Base.decode64!() |> :zlib.uncompress()
  rescue
    _ -> body
  end
end
