defmodule Front.Audit.UI.Test do
  use ExUnit.Case, async: false
  use FrontWeb.ConnCase

  alias Support.Stubs.{DB, UUID}
  alias InternalApi.Audit.Event.{Medium, Operation, Resource}

  setup %{conn: conn} do
    Cacheman.clear(:front)

    Support.Stubs.init()
    Support.Stubs.build_shared_factories()

    user = DB.first(:users)
    organization = DB.first(:organizations)
    org_id = organization.id

    Support.Stubs.Feature.enable_feature(org_id, :audit_logs)
    Support.Stubs.PermissionPatrol.allow_everything(org_id, user.id)

    conn =
      conn
      |> put_req_header("x-semaphore-org-id", org_id)
      |> put_req_header("x-semaphore-user-id", user.id)

    [conn: conn, org_id: org_id]
  end

  defp insert_event(org_id, opts) do
    DB.insert(
      :audit_events,
      Map.merge(
        %{
          org_id: org_id,
          resource: Resource.value(:Secret),
          operation: Operation.value(:Added),
          user_id: UUID.gen(),
          username: "shiroyasha",
          ip_address: "189.0.12.2",
          operation_id: UUID.gen(),
          timestamp: Google.Protobuf.Timestamp.new(seconds: 1_522_754_259),
          resource_id: UUID.gen(),
          resource_name: "my-secret",
          metadata: Poison.encode!(%{"hello" => "world"}),
          medium: Medium.value(:API),
          description: "Added a secret"
        },
        Map.new(opts)
      )
    )
  end

  test "GET /audit/csv streams paginated CSV", %{conn: conn, org_id: org_id} do
    insert_event(org_id, operation: Operation.value(:Added), medium: Medium.value(:API))

    insert_event(org_id,
      operation: Operation.value(:Removed),
      medium: Medium.value(:Web),
      timestamp: Google.Protobuf.Timestamp.new(seconds: 1_522_754_000)
    )

    GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
      events = DB.all(:audit_events) |> Enum.map(&Support.Stubs.AuditLog.Grpc.serialize_event/1)

      InternalApi.Audit.PaginatedListResponse.new(
        events: events,
        next_page_token: "",
        previous_page_token: ""
      )
    end)

    conn = get(conn, "/audit/csv")

    assert conn.status == 200
    assert get_resp_header(conn, "content-type") |> hd() =~ "text/csv"

    body = conn.resp_body
    lines = String.split(body, "\r\n", trim: true)

    assert hd(lines) ==
             "resource,operation,medium,user_id,username,resource_id,resource_name,ip_address,description,metadata,timestamp"

    assert length(lines) == 3
    assert Enum.at(lines, 1) =~ "Secret,Added,API"
    assert Enum.at(lines, 2) =~ "Secret,Removed,Web"
  end

  test "GET /audit/csv streams across multiple pages", %{conn: conn, org_id: org_id} do
    insert_event(org_id, operation: Operation.value(:Added), medium: Medium.value(:API))

    insert_event(org_id,
      operation: Operation.value(:Removed),
      medium: Medium.value(:Web),
      timestamp: Google.Protobuf.Timestamp.new(seconds: 1_522_754_000)
    )

    {:ok, counter} = Agent.start_link(fn -> 0 end)

    GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
      [first, second | _] =
        DB.all(:audit_events) |> Enum.map(&Support.Stubs.AuditLog.Grpc.serialize_event/1)

      case Agent.get_and_update(counter, fn n -> {n, n + 1} end) do
        0 ->
          InternalApi.Audit.PaginatedListResponse.new(
            events: [first],
            next_page_token: "page-2",
            previous_page_token: ""
          )

        _ ->
          InternalApi.Audit.PaginatedListResponse.new(
            events: [second],
            next_page_token: "",
            previous_page_token: ""
          )
      end
    end)

    conn = get(conn, "/audit/csv")

    assert conn.status == 200
    lines = conn.resp_body |> String.split("\r\n", trim: true)
    assert length(lines) == 3
    assert Enum.at(lines, 1) =~ "Secret,Added,API"
    assert Enum.at(lines, 2) =~ "Secret,Removed,Web"
  end

  test "GET /audit/csv returns 502 when first page fails", %{conn: conn} do
    GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
      raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "audit unavailable"
    end)

    conn = get(conn, "/audit/csv")

    assert conn.status == 502
    assert get_resp_header(conn, "content-disposition") == []
    assert get_resp_header(conn, "content-type") |> hd() =~ "text/plain"
    assert conn.resp_body =~ "Failed to export audit logs"
  end

  test "GET /audit/csv aborts mid-stream on upstream failure (no fake error row)", %{conn: conn} do
    {:ok, counter} = Agent.start_link(fn -> 0 end)

    GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
      case Agent.get_and_update(counter, fn n -> {n, n + 1} end) do
        0 ->
          InternalApi.Audit.PaginatedListResponse.new(
            events: [],
            next_page_token: "page-2",
            previous_page_token: ""
          )

        _ ->
          raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "boom"
      end
    end)

    assert_raise RuntimeError, ~r/audit_csv_export_upstream_failed/, fn ->
      get(conn, "/audit/csv")
    end
  end

  test "GET /audit/csv aborts when pagination token does not advance", %{conn: conn} do
    GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
      InternalApi.Audit.PaginatedListResponse.new(
        events: [],
        next_page_token: "stuck",
        previous_page_token: ""
      )
    end)

    assert_raise RuntimeError, ~r/audit_csv_export_pagination_stalled/, fn ->
      get(conn, "/audit/csv")
    end
  end

  describe "GET /audit/csv with a date range" do
    setup do
      {:ok, requests} = Agent.start_link(fn -> [] end)

      GrpcMock.stub(AuditMock, :paginated_list, fn req, _ ->
        Agent.update(requests, &[req | &1])

        InternalApi.Audit.PaginatedListResponse.new(
          events: [],
          next_page_token:
            case req.page_token do
              "" -> "page-2"
              "page-2" -> "page-3"
              _ -> ""
            end,
          previous_page_token: ""
        )
      end)

      [requests: requests]
    end

    defp sent_requests(requests), do: requests |> Agent.get(& &1) |> Enum.reverse()

    test "no range sends no bounds (old behaviour)", %{conn: conn, requests: requests} do
      conn = get(conn, "/audit/csv")

      assert conn.status == 200

      assert get_resp_header(conn, "content-disposition") == [
               ~s(attachment; filename="audit.csv")
             ]

      for req <- sent_requests(requests) do
        assert req.from_timestamp == nil
        assert req.to_timestamp == nil
      end
    end

    test "empty params are the same as no range", %{conn: conn, requests: requests} do
      conn = get(conn, "/audit/csv", %{"from" => "", "to" => ""})

      assert conn.status == 200
      assert [%{from_timestamp: nil, to_timestamp: nil} | _] = sent_requests(requests)
    end

    test "sends the range as UTC day bounds on every page, 'to' day inclusive", %{
      conn: conn,
      requests: requests
    } do
      conn = get(conn, "/audit/csv", %{"from" => "2026-09-01", "to" => "2026-09-30"})

      assert conn.status == 200

      assert get_resp_header(conn, "content-disposition") == [
               ~s(attachment; filename="audit_2026-09-01_2026-09-30.csv")
             ]

      from = DateTime.to_unix(~U[2026-09-01 00:00:00Z])
      to = DateTime.to_unix(~U[2026-10-01 00:00:00Z])

      sent = sent_requests(requests)
      assert Enum.map(sent, & &1.page_token) == ["", "page-2", "page-3"]

      for req <- sent do
        assert req.from_timestamp.seconds == from
        assert req.to_timestamp.seconds == to
      end
    end

    test "a single day covers that whole day", %{conn: conn, requests: requests} do
      conn = get(conn, "/audit/csv", %{"from" => "2026-02-28", "to" => "2026-02-28"})

      assert conn.status == 200
      [req | _] = sent_requests(requests)
      assert req.from_timestamp.seconds == DateTime.to_unix(~U[2026-02-28 00:00:00Z])
      assert req.to_timestamp.seconds == DateTime.to_unix(~U[2026-03-01 00:00:00Z])
    end

    test "open-ended ranges", %{conn: conn, requests: requests} do
      conn = get(conn, "/audit/csv", %{"from" => "2026-09-01"})
      assert conn.status == 200

      assert get_resp_header(conn, "content-disposition") == [
               ~s(attachment; filename="audit_2026-09-01_now.csv")
             ]

      [req | _] = sent_requests(requests)
      assert req.from_timestamp.seconds == DateTime.to_unix(~U[2026-09-01 00:00:00Z])
      assert req.to_timestamp == nil

      Agent.update(requests, fn _ -> [] end)

      conn = get(conn, "/audit/csv", %{"to" => "2026-09-01"})
      assert conn.status == 200
      [req | _] = sent_requests(requests)
      assert req.from_timestamp == nil
      assert req.to_timestamp.seconds == DateTime.to_unix(~U[2026-09-02 00:00:00Z])
    end

    test "'from' after 'to' is a 400 and never calls the audit service", %{
      conn: conn,
      requests: requests
    } do
      conn = get(conn, "/audit/csv", %{"from" => "2026-09-30", "to" => "2026-09-01"})

      assert conn.status == 400
      assert conn.resp_body =~ "must not be after"
      assert get_resp_header(conn, "content-disposition") == []
      assert sent_requests(requests) == []
    end

    test "malformed dates are a 400", %{conn: conn, requests: requests} do
      for params <- [
            %{"from" => "yesterday"},
            %{"to" => "2026-13-01"},
            %{"from" => "2026-09-01T00:00:00Z"},
            %{"from" => ["2026-09-01"]},
            %{"to" => "2026-09-01\r\nX-Injected: 1"},
            %{"to" => "9999-12-31"},
            %{"from" => "1969-12-31"}
          ] do
        conn = get(conn, "/audit/csv", params)

        assert conn.status == 400, "expected 400 for #{inspect(params)}"
        assert get_resp_header(conn, "content-disposition") == []
      end

      assert sent_requests(requests) == []
    end

    test "INVALID_ARGUMENT from the audit service is a 400, not a 502", %{conn: conn} do
      GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
        raise GRPC.RPCError,
          status: GRPC.Status.invalid_argument(),
          message: "to_timestamp is out of range"
      end)

      conn = get(conn, "/audit/csv", %{"to" => "2026-09-01"})

      assert conn.status == 400
      assert conn.resp_body =~ "to_timestamp is out of range"
    end
  end

  describe "GET /audit/csv/page" do
    @header "resource,operation,medium,user_id,username,resource_id,resource_name,ip_address,description,metadata,timestamp"

    # A fake audit service holding `count` events (event-1 is the newest),
    # served `batch` at a time with "p<offset>" cursors. Records every request.
    defp fake_audit(count, batch) do
      {:ok, requests} = Agent.start_link(fn -> [] end)

      GrpcMock.stub(AuditMock, :paginated_list, fn req, _ ->
        Agent.update(requests, &[req | &1])

        offset =
          case req.page_token do
            "" -> 0
            "p" <> n -> String.to_integer(n)
          end

        last = min(offset + batch, count)

        events =
          if offset < last,
            do: Enum.map((offset + 1)..last, &fake_event/1),
            else: []

        InternalApi.Audit.PaginatedListResponse.new(
          events: events,
          next_page_token: if(last < count, do: "p#{last}", else: ""),
          previous_page_token: ""
        )
      end)

      requests
    end

    defp fake_event(i) do
      InternalApi.Audit.Event.new(
        resource: Resource.value(:Secret),
        operation: Operation.value(:Added),
        medium: Medium.value(:API),
        description: "event-#{i}",
        timestamp: Google.Protobuf.Timestamp.new(seconds: 1_800_000_000 - i)
      )
    end

    defp sent(requests), do: requests |> Agent.get(& &1) |> Enum.reverse()

    defp lines(conn), do: String.split(conn.resp_body, "\r\n", trim: true)

    defp descriptions(csv_lines) do
      csv_lines
      |> Enum.reject(&(&1 == @header))
      |> Enum.map(fn line -> Regex.run(~r/event-\d+/, line) |> hd() end)
    end

    defp next_cursor(conn), do: conn |> get_resp_header("x-audit-next-cursor") |> hd()
    defp rows(conn), do: conn |> get_resp_header("x-audit-rows") |> hd()

    test "first page has the header, the rows and the next cursor", %{conn: conn, org_id: org_id} do
      requests = fake_audit(3, 2)

      {:ok, page} = Front.Audit.UI.csv_page(org_id, %{from: nil, to: nil}, "", max_rows: 2)
      body = page.csv |> IO.iodata_to_binary() |> String.split("\r\n", trim: true)

      assert hd(body) == @header
      assert descriptions(body) == ["event-1", "event-2"]
      assert page.rows == 2
      assert page.next_cursor == "p2"
      assert [%{page_token: "", page_size: 500, org_id: ^org_id}] = sent(requests)

      conn = get(conn, "/audit/csv/page")

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "text/csv"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "content-disposition") == []
      assert hd(lines(conn)) == @header
    end

    test "accepts the browser's default Accept header", %{conn: conn} do
      fake_audit(2, 2)

      conn = conn |> put_req_header("accept", "*/*") |> get("/audit/csv/page")

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") |> hd() =~ "text/csv"
    end

    test "an Accept header of only text/csv is refused by the browser pipeline", %{conn: conn} do
      fake_audit(2, 2)

      assert_error_sent(406, fn ->
        conn |> put_req_header("accept", "text/csv") |> get("/audit/csv/page")
      end)
    end

    test "a middle page has no header and continues from the cursor", %{conn: conn} do
      requests = fake_audit(10, 2)

      {:ok, page} = Front.Audit.UI.csv_page("org", %{from: nil, to: nil}, "p2", max_rows: 4)
      body = page.csv |> IO.iodata_to_binary() |> String.split("\r\n", trim: true)

      refute @header in body
      assert descriptions(body) == ["event-3", "event-4", "event-5", "event-6"]
      assert page.next_cursor == "p6"
      assert Enum.map(sent(requests), & &1.page_token) == ["p2", "p4"]

      conn = get(conn, "/audit/csv/page", %{"cursor" => "p2"})
      assert conn.status == 200
      refute @header in lines(conn)
      assert hd(descriptions(lines(conn))) == "event-3"
    end

    test "the last page returns an empty cursor", %{conn: conn} do
      fake_audit(5, 2)

      conn = get(conn, "/audit/csv/page", %{"cursor" => "p4"})

      assert conn.status == 200
      assert descriptions(lines(conn)) == ["event-5"]
      assert next_cursor(conn) == ""
      assert rows(conn) == "1"
    end

    test "one request reads several audit batches until the log ends", %{conn: conn} do
      requests = fake_audit(7, 2)

      conn = get(conn, "/audit/csv/page")

      assert conn.status == 200
      assert rows(conn) == "7"
      assert next_cursor(conn) == ""
      assert length(descriptions(lines(conn))) == 7
      assert Enum.map(sent(requests), & &1.page_token) == ["", "p2", "p4", "p6"]
    end

    test "following the cursors returns every row exactly once, in order", %{org_id: org_id} do
      fake_audit(23, 4)

      {pages, all_lines} =
        Stream.unfold("", fn
          :done ->
            nil

          cursor ->
            {:ok, page} =
              Front.Audit.UI.csv_page(org_id, %{from: nil, to: nil}, cursor, max_rows: 5)

            next = if page.next_cursor == "", do: :done, else: page.next_cursor
            {page, next}
        end)
        |> Enum.map_reduce([], fn page, acc ->
          {page, acc ++ (page.csv |> IO.iodata_to_binary() |> String.split("\r\n", trim: true))}
        end)

      assert length(pages) > 1
      assert Enum.count(all_lines, &(&1 == @header)) == 1
      assert hd(all_lines) == @header
      assert descriptions(all_lines) == Enum.map(1..23, &"event-#{&1}")
      assert Enum.sum(Enum.map(pages, & &1.rows)) == 23
    end

    test "an empty range returns only the header and no cursor", %{conn: conn} do
      fake_audit(0, 2)

      conn = get(conn, "/audit/csv/page", %{"from" => "2026-01-01", "to" => "2026-01-02"})

      assert conn.status == 200
      assert lines(conn) == [@header]
      assert next_cursor(conn) == ""
      assert rows(conn) == "0"
    end

    test "the range is sent on every audit call", %{conn: conn} do
      requests = fake_audit(5, 2)

      conn = get(conn, "/audit/csv/page", %{"from" => "2026-09-01", "to" => "2026-09-30"})
      assert conn.status == 200

      sent = sent(requests)
      assert length(sent) == 3

      for req <- sent do
        assert req.from_timestamp.seconds == DateTime.to_unix(~U[2026-09-01 00:00:00Z])
        assert req.to_timestamp.seconds == DateTime.to_unix(~U[2026-10-01 00:00:00Z])
      end
    end

    test "a malformed cursor is a 400 and never calls the audit service", %{conn: conn} do
      requests = fake_audit(5, 2)

      for cursor <- ["a b", "abc\r\nX-Injected: 1", "../etc", String.duplicate("a", 2_049)] do
        conn = get(conn, "/audit/csv/page", %{"cursor" => cursor})
        assert conn.status == 400, "expected 400 for #{inspect(cursor)}"
        assert conn.resp_body =~ "cursor"
      end

      conn = get(conn, "/audit/csv/page", %{"cursor" => ["p2"]})
      assert conn.status == 400

      assert sent(requests) == []
    end

    test "a cursor the audit service rejects is a 400", %{conn: conn} do
      GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
        raise GRPC.RPCError,
          status: GRPC.Status.invalid_argument(),
          message: "page_token is invalid"
      end)

      conn = get(conn, "/audit/csv/page", %{"cursor" => "bm90LWEtY3Vyc29y"})

      assert conn.status == 400
      assert conn.resp_body =~ "page_token is invalid"
    end

    test "a bad date range is a 400", %{conn: conn} do
      requests = fake_audit(5, 2)

      conn = get(conn, "/audit/csv/page", %{"from" => "2026-09-30", "to" => "2026-09-01"})

      assert conn.status == 400
      assert sent(requests) == []
    end

    test "an unreachable audit service is a retriable 502 with no internal text", %{conn: conn} do
      original = Application.fetch_env!(:front, :audit_grpc_endpoint)
      {:ok, socket} = :gen_tcp.listen(0, [])
      {:ok, port} = :inet.port(socket)
      :gen_tcp.close(socket)

      Application.put_env(:front, :audit_grpc_endpoint, "127.0.0.1:#{port}")
      on_exit(fn -> Application.put_env(:front, :audit_grpc_endpoint, original) end)

      assert {:error, {:connect, _reason}} =
               Front.Audit.UI.csv_page("org", %{from: nil, to: nil}, "")

      conn = get(conn, "/audit/csv/page")

      assert conn.status == 502
      assert conn.resp_body == "Failed to export audit logs"
      refute conn.resp_body =~ "connection"
      assert get_resp_header(conn, "x-audit-next-cursor") == []
    end

    test "bad input stays a 400 and is never retried as a transport failure", %{conn: conn} do
      for params <- [%{"from" => "yesterday"}, %{"cursor" => "not*base64"}] do
        conn = get(conn, "/audit/csv/page", params)
        assert conn.status == 400, "expected 400 for #{inspect(params)}"
      end
    end

    test "an audit failure on the first batch is a 502", %{conn: conn} do
      GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
        raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "audit unavailable"
      end)

      conn = get(conn, "/audit/csv/page", %{"cursor" => "p2"})

      assert conn.status == 502
      assert get_resp_header(conn, "x-audit-next-cursor") == []
    end

    test "an audit failure after some batches returns those rows and resumes after them", %{
      conn: conn
    } do
      {:ok, calls} = Agent.start_link(fn -> 0 end)

      GrpcMock.stub(AuditMock, :paginated_list, fn req, _ ->
        case Agent.get_and_update(calls, &{&1, &1 + 1}) do
          0 ->
            assert req.page_token == ""

            InternalApi.Audit.PaginatedListResponse.new(
              events: [fake_event(1), fake_event(2)],
              next_page_token: "p2"
            )

          _ ->
            raise GRPC.RPCError, status: GRPC.Status.unavailable(), message: "boom"
        end
      end)

      conn = get(conn, "/audit/csv/page")

      assert conn.status == 200
      assert descriptions(lines(conn)) == ["event-1", "event-2"]
      assert next_cursor(conn) == "p2"
    end

    test "a cursor that does not advance is a 502, not an endless export", %{conn: conn} do
      GrpcMock.stub(AuditMock, :paginated_list, fn _req, _ ->
        InternalApi.Audit.PaginatedListResponse.new(events: [], next_page_token: "stuck")
      end)

      conn = get(conn, "/audit/csv/page", %{"cursor" => "stuck"})

      assert conn.status == 502
    end

    test "stops early once the time budget is spent", %{org_id: org_id} do
      requests = fake_audit(10, 2)

      {:ok, page} = Front.Audit.UI.csv_page(org_id, %{from: nil, to: nil}, "", budget_ms: 0)

      assert page.rows == 2
      assert page.next_cursor == "p2"
      assert length(sent(requests)) == 1
    end

    test "allowed with only the audit log view permission", %{conn: conn, org_id: org_id} do
      user = DB.first(:users)
      Support.Stubs.PermissionPatrol.remove_all_permissions()

      Support.Stubs.PermissionPatrol.add_permissions(
        org_id,
        user.id,
        "organization.view,organization.audit_logs.view"
      )

      fake_audit(1, 2)

      conn = get(conn, "/audit/csv/page")

      assert conn.status == 200
      assert rows(conn) == "1"
    end

    test "forbidden without the audit log view permission", %{conn: conn, org_id: org_id} do
      user = DB.first(:users)
      Support.Stubs.PermissionPatrol.remove_all_permissions()

      Support.Stubs.PermissionPatrol.allow_everything_except(
        org_id,
        user.id,
        "organization.audit_logs.view"
      )

      requests = fake_audit(5, 2)

      conn = get(conn, "/audit/csv/page")

      assert conn.status == 404
      assert get_resp_header(conn, "x-audit-next-cursor") == []
      assert sent(requests) == []
    end

    test "not found when audit logs are disabled for the organization", %{
      conn: conn,
      org_id: org_id
    } do
      Support.Stubs.Feature.disable_feature(org_id, :audit_logs)
      requests = fake_audit(5, 2)

      conn = get(conn, "/audit/csv/page")

      assert conn.status == 404
      assert sent(requests) == []
    end

    test "only the caller's organization is requested", %{conn: conn, org_id: org_id} do
      requests = fake_audit(3, 2)

      conn =
        conn
        |> get("/audit/csv/page", %{"org_id" => UUID.gen()})

      assert conn.status == 200
      assert Enum.all?(sent(requests), &(&1.org_id == org_id))
    end
  end
end
