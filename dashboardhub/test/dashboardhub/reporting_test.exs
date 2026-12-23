defmodule Dashboardhub.Reporting.Test do
  @moduledoc """
  What the service tells others about its work: metrics, log lines, error reports and queries.
  """

  use ExUnit.Case

  import Dashboardhub.Messages
  import ExUnit.CaptureIO
  import ExUnit.CaptureLog

  require Logger

  alias Dashboardhub.Store

  @apis [:public, :internal]
  @bad_id "xaaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"

  setup do
    Store.clear!()
    :ok
  end

  describe "metrics" do
    setup do
      {:ok, socket} = :gen_udp.open(8125, [:binary, active: false, reuseaddr: true])
      on_exit(fn -> :gen_udp.close(socket) end)
      {:ok, socket: socket}
    end

    test "a list reports the time of the query and of the whole call", %{socket: socket} do
      for {api, name} <- [public: "list_dashboard", internal: "list"] do
        request(api, :list, [0, ""])
        prefix = "tagged.dashboardhub.dev.no_tag.no_tag.no_tag.dashboardhub."

        assert packets(socket) == [
                 prefix <> "query_dashboard_list.duration:N|ms",
                 prefix <> name <> ".duration:N|ms"
               ]
      end
    end

    test "nothing else reports a metric, also not a list that is refused", %{socket: socket} do
      for api <- @apis do
        request(api, :create, [dashboard("a", "", [])])
        request(api, :get, ["a"])
        request(api, :update, ["a", dashboard("a", "", [])])
        request(api, :delete, ["a"])
        request(api, :list, [101, ""])
      end

      assert packets(socket) == []
    end
  end

  describe "log" do
    @ids ~s("12345678-1234-5678-0000-010101010101" "12345678-1234-5678-0000-010101010102")
    @content ~s(%{"__unknown_fields__" => [], "metadata" => %{"__unknown_fields__" => [], ) <>
               ~s("create_time" => 0, "id" => "", "name" => "a", "title" => "A", "update_time" => 0}, ) <>
               ~s("spec" => %{"__unknown_fields__" => [], "widgets" => [%{"__unknown_fields__" => [], ) <>
               ~s("filters" => %{"branch" => "main", "project_id" => "p"}, "name" => "w", ) <>
               ~s("type" => "list_pipelines"}]}})

    test "each call writes one line" do
      widgets = [{"w", "list_pipelines", [{"project_id", "p"}, {"branch", "main"}]}]
      message = dashboard("a", "", widgets)

      for api <- @apis do
        assert lines(api, :create, [message]) == [~s(Create Dashboard #{@ids} "a" #{@content})]

        assert lines(api, :update, ["a", message]) ==
                 [~s(Update Dashboard #{@ids} "a" #{@content})]

        assert lines(api, :delete, ["a"]) == [~s(Delete Dashboard #{@ids} "a")]
      end

      meta =
        ~s(%InternalApi.Dashboardhub.RequestMeta{api_version: "", kind: "", req_id: "", ) <>
          ~s(org_id: "#{org()}", user_id: "#{user()}", __unknown_fields__: []})

      assert lines(:public, :get, ["a"]) == [
               ~s(Get Dashboard #{@ids} %Semaphore.Dashboards.V1alpha.GetDashboardRequest{) <>
                 ~s(id_or_name: "a", __unknown_fields__: []})
             ]

      assert lines(:internal, :get, ["a"]) == [
               ~s(Describe Dashboard #{@ids} %InternalApi.Dashboardhub.DescribeRequest{) <>
                 ~s(metadata: #{meta}, id_or_name: "a", __unknown_fields__: []})
             ]

      assert lines(:public, :list, [7, ""]) == [
               ~s(Listing #{@ids} %Semaphore.Dashboards.V1alpha.ListDashboardsRequest{) <>
                 ~s(page_size: 7, page_token: "", __unknown_fields__: []})
             ]

      assert lines(:internal, :list, [7, ""]) == [
               ~s(Listing #{@ids} %InternalApi.Dashboardhub.ListRequest{) <>
                 ~s(metadata: #{meta}, page_size: 7, page_token: "", __unknown_fields__: []})
             ]
    end

    test "an exception is logged with its text" do
      log = capture_log(fn -> request(:public, :get, [@bad_id]) end)
      assert log =~ "[error] ** (Ecto.Query.CastError)"
      assert log =~ "cannot be dumped to type :binary_id"
    end

    test "a call that is refused writes no error" do
      for api <- @apis,
          {method, args} <- [
            {:get, ["nope"]},
            {:delete, ["nope"]},
            {:list, [101, ""]},
            {:create, [dashboard("A", "", [])]}
          ] do
        assert errors(api, method, args) == []
      end
    end

    test "an exception writes one error, also when only the answer can't be written" do
      content = %{"metadata" => %{"name" => "a", "title" => 1}, "spec" => %{"widgets" => []}}
      {:ok, _} = Store.save(org(), "a", content)

      for api <- @apis do
        assert [_] = errors(api, :create, [""])
        assert [_] = errors(api, :get, [@bad_id])
        assert [_] = errors(api, :list, [1, "abc"])

        assert [error] = errors(api, :get, ["a"])
        assert error =~ "EncodeError"
      end
    end

    test "a dashboard with many widgets is one line too" do
      widgets = for n <- 1..120, do: {"w#{n}", "list_pipelines", []}
      assert [line] = lines(:public, :create, [dashboard("a", "", widgets)])
      assert line =~ ~s("name" => "w1")
    end
  end

  describe "error reports" do
    setup do
      before = Application.get_all_env(:sentry)
      port = Dashboardhub.FakeEndpoint.start(self())
      Application.put_env(:sentry, :dsn, "http://public:secret@127.0.0.1:#{port}/1")
      Application.put_env(:sentry, :environment_name, "prod")
      logger(:add)

      on_exit(fn ->
        logger(:remove)
        for {key, _} <- Application.get_all_env(:sentry), do: Application.delete_env(:sentry, key)
        Application.put_all_env(sentry: before)
      end)
    end

    test "the log backend of production takes errors, and prints nothing for a warning" do
      logger(:remove)

      printed =
        capture_io(:stderr, fn ->
          Dashboardhub.Application.report_errors()
          Logger.warning("a warning")
          Process.sleep(100)
        end)

      :ok = :logger.remove_handler_filter(LoggerBackends, :only_errors)
      refute printed =~ "deprecated"
      assert Sentry.LoggerBackend in :gen_event.which_handlers(LoggerBackends)
    end

    test "none is sent as long as the environment isn't among the included ones" do
      request(:public, :create, [""])
      request(:public, :create, [dashboard("A", "", [])])
      refute_receive {:http_request, _, _}, 500
    end

    test "a refused call is reported once, one that finds nothing isn't" do
      Application.put_env(:sentry, :included_environments, ["prod"])

      for api <- @apis do
        for {method, args, message} <- [
              {:list, [101, ""], "Page size can't exceed 100"},
              {:create, [dashboard("Aa", "", [])], "name should contain only lowercase letters"},
              {:create, [dashboard("a", "", [{"", "x", []}])], "widget type should be one of"}
            ] do
          request(api, method, args)
          report = report()

          assert report["message"] =~ message
          assert report["extra"] == %{"request_id" => "", "status" => "InvalidArgument"}
          assert report["level"] == "error"
          assert report["environment"] == "prod"
          assert report["exception"] == nil
          refute_receive {:http_request, _, _}, 300
        end

        assert %{status: "5"} = request(api, :get, ["nope"])
        refute_receive {:http_request, _, _}, 300
      end
    end

    test "an exception is reported once" do
      Application.put_env(:sentry, :included_environments, ["prod"])

      for api <- @apis,
          {method, args, type} <- [
            {:create, [""], "KeyError"},
            {:get, [@bad_id], "Ecto.Query.CastError"},
            {:list, [1, "abc"], "ArgumentError"}
          ] do
        assert %{status: "2"} = request(api, method, args)
        report = report()

        assert [%{"type" => ^type, "value" => value}] = report["exception"]
        assert report["message"] == "(#{type} #{value})"
        assert report["extra"] == %{"request_id" => ""}
        refute_receive {:http_request, _, _}, 300
      end
    end

    test "a crash of a process that nobody watches is reported" do
      Application.put_env(:sentry, :included_environments, ["prod"])
      spawn(fn -> raise "nobody rescues this" end)

      assert [%{"type" => "RuntimeError", "value" => "nobody rescues this"}] =
               report()["exception"]
    end
  end

  test "each call uses the same queries as before" do
    owner = self()

    :telemetry.attach(
      "queries",
      [:dashboardhub, :repo, :query],
      fn _event, _times, query, _config -> send(owner, {:query, query.query}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("queries") end)

    for api <- @apis do
      request(api, :create, [dashboard("a", "", [])])
      assert ["INSERT INTO" <> _] = queries()

      request(api, :get, ["a"])
      assert ["SELECT" <> _] = queries()

      request(api, :update, ["a", dashboard("b", "", [])])
      assert ["SELECT" <> _, "UPDATE" <> _] = queries()

      # Nothing is written if nothing changes.
      request(api, :update, ["b", dashboard("b", "", [])])
      assert ["SELECT" <> _] = queries()

      request(api, :list, [0, ""])
      assert ["SELECT" <> list] = queries()
      assert list =~ "ORDER BY" and list =~ "LIMIT"

      request(api, :delete, ["b"])
      assert ["SELECT" <> _, "DELETE" <> _] = queries()

      request(api, :create, [dashboard("A", "", [])])
      assert [] = queries()
    end
  end

  # Helpers

  defp lines(api, method, args) do
    log = capture_log([format: "$message\n", level: :info], fn -> request(api, method, args) end)
    String.split(log, "\n", trim: true)
  end

  # The server may write to the log after it has answered.
  defp errors(api, method, args) do
    log =
      capture_log([format: "<$level> $message", level: :warning], fn ->
        request(api, method, args)
        Process.sleep(100)
      end)

    ~r/<error>/ |> Regex.split(log) |> tl()
  end

  defp packets(socket) do
    case :gen_udp.recv(socket, 0, 300) do
      {:ok, {_address, _port, packet}} ->
        [String.replace(packet, ~r/:\d+\|ms/, ":N|ms") | packets(socket)]

      {:error, :timeout} ->
        []
    end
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

    body |> unpack() |> Jason.decode!()
  end

  # As plain, compressed or encoded text, depending on the version of the client.
  defp unpack("{" <> _ = body), do: body
  defp unpack(<<31, 139>> <> _ = body), do: :zlib.gunzip(body)
  defp unpack(body), do: body |> Base.decode64!() |> :zlib.uncompress()

  # Newer versions of Elixir have the log backends in a library.
  defp logger(action) do
    if Code.ensure_loaded?(LoggerBackends) do
      apply(LoggerBackends, action, [Sentry.LoggerBackend])
    else
      apply(Logger, :"#{action}_backend", [Sentry.LoggerBackend])
    end
  end
end
