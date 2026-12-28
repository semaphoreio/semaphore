defmodule Front.Audit.UI do
  require Logger

  alias Front.Audit.EventsDecorator
  alias InternalApi.Audit.Event.{Medium, Operation, Resource}
  alias InternalApi.Audit.PaginatedListRequest.Direction

  @csv_headers [
    "resource",
    "operation",
    "medium",
    "user_id",
    "username",
    "resource_id",
    "resource_name",
    "ip_address",
    "description",
    "metadata",
    "timestamp"
  ]

  @csv_page_size 500

  @no_range %{from: nil, to: nil}

  @doc """
  Parses the optional "from" and "to" CSV export params (YYYY-MM-DD, UTC).
  Both days are inclusive: "to" covers the whole day, so the upper bound
  sent to the audit service is the start of the following day.
  """
  def parse_csv_range(params) do
    with {:ok, from} <- parse_date(params, "from"),
         {:ok, to} <- parse_date(params, "to"),
         :ok <- validate_range(from, to) do
      {:ok, %{from: start_of_day(from), to: start_of_day(to && Date.add(to, 1))}}
    end
  end

  defp parse_date(params, key) do
    case Map.get(params, key) do
      value when value in [nil, ""] ->
        {:ok, nil}

      value when is_binary(value) ->
        with {:ok, date} <- Date.from_iso8601(String.trim(value)),
             true <- in_supported_range?(date) do
          {:ok, date}
        else
          _ -> {:error, "Invalid \"#{key}\" date, expected YYYY-MM-DD"}
        end

      _ ->
        {:error, "Invalid \"#{key}\" date, expected YYYY-MM-DD"}
    end
  end

  # Audit events can't predate 1970, and "to" + 1 day must still be a valid date.
  @min_date ~D[1970-01-01]
  @max_date ~D[9999-12-30]

  defp in_supported_range?(date),
    do: Date.compare(date, @min_date) != :lt and Date.compare(date, @max_date) != :gt

  defp validate_range(from, to) when is_nil(from) or is_nil(to), do: :ok

  defp validate_range(from, to) do
    if Date.compare(from, to) == :gt,
      do: {:error, "The \"from\" date must not be after the \"to\" date"},
      else: :ok
  end

  defp start_of_day(nil), do: nil
  defp start_of_day(date), do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC")

  def start_csv_stream(org_id, range \\ @no_range) do
    endpoint = Application.fetch_env!(:front, :audit_grpc_endpoint)

    with {:ok, channel} <- Front.Grpc.connect(endpoint),
         {:ok, response} <- fetch_page(channel, org_id, range, "") do
      {:ok, channel, response}
    end
  end

  # Page mode: one HTTP request returns at most @csv_export_page_rows rows and
  # stops early once @csv_export_page_budget_ms is spent, so every request ends
  # well inside the 30 s edge timeout no matter how large the log is. The
  # browser follows next_cursor until it is empty.
  @csv_export_page_rows 5_000
  @csv_export_page_budget_ms 8_000
  @csv_export_call_timeout_ms 12_000

  # Cursors are url-safe base64 tokens issued by the audit service.
  @cursor_format ~r/\A[A-Za-z0-9_\-]*={0,2}\z/
  @cursor_max_length 2_048

  @doc """
  Validates the optional "cursor" param of the page-mode CSV export.
  An absent or empty cursor means the first page.
  """
  def parse_csv_cursor(params) do
    case Map.get(params, "cursor") do
      nil ->
        {:ok, ""}

      cursor when is_binary(cursor) and byte_size(cursor) <= @cursor_max_length ->
        if Regex.match?(@cursor_format, cursor),
          do: {:ok, cursor},
          else: {:error, "Invalid \"cursor\""}

      _ ->
        {:error, "Invalid \"cursor\""}
    end
  end

  @doc """
  Fetches one page of the CSV export starting at `cursor` ("" = first page).

  Returns `{:ok, %{csv: iodata, rows: n, next_cursor: token}}`, where an empty
  `next_cursor` means the export is complete. The CSV header row is included
  only on the first page, so concatenating every page gives one valid file.
  If the audit service fails after at least one batch was read, the rows read
  so far are returned with the cursor after them, so the caller resumes
  without losing or repeating rows.
  """
  def csv_page(org_id, range, cursor, opts \\ []) do
    max_rows = Keyword.get(opts, :max_rows, @csv_export_page_rows)
    budget_ms = Keyword.get(opts, :budget_ms, @csv_export_page_budget_ms)
    endpoint = Application.fetch_env!(:front, :audit_grpc_endpoint)
    deadline = System.monotonic_time(:millisecond) + budget_ms

    # A connect failure is a transport problem, not a bad request: tag it so
    # the caller doesn't mistake grpc's string error for a parse error.
    with {:ok, channel} <- connect_for_page(endpoint) do
      header = if cursor == "", do: [@csv_headers], else: []

      try do
        collect_page(channel, org_id, range, cursor, %{
          batches: [header],
          count: 0,
          max_rows: max_rows,
          deadline: deadline,
          progressed?: false
        })
      after
        GRPC.Stub.disconnect(channel)
      end
    end
  end

  defp connect_for_page(endpoint) do
    case Front.Grpc.connect(endpoint) do
      {:ok, channel} -> {:ok, channel}
      {:error, reason} -> {:error, {:connect, reason}}
    end
  end

  defp collect_page(channel, org_id, range, cursor, acc) do
    case fetch_page(channel, org_id, range, cursor, timeout: @csv_export_call_timeout_ms) do
      {:ok, response} ->
        next = response.next_page_token || ""

        if next != "" and next == cursor do
          Logger.error(
            "Audit CSV page aborted: pagination did not advance (token=#{inspect(cursor)})"
          )

          {:error, :pagination_stalled}
        else
          rows = Enum.map(response.events, &event_to_csv_row/1)

          acc = %{
            acc
            | batches: [rows | acc.batches],
              count: acc.count + length(rows),
              progressed?: true
          }

          if next == "" or page_full?(acc) do
            {:ok, page_result(acc, next)}
          else
            collect_page(channel, org_id, range, next, acc)
          end
        end

      {:error, reason} when acc.progressed? ->
        Logger.warning("Audit CSV page cut short, returning rows read so far: #{inspect(reason)}")

        {:ok, page_result(acc, cursor)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp page_full?(acc) do
    acc.count >= acc.max_rows or System.monotonic_time(:millisecond) >= acc.deadline
  end

  defp page_result(acc, next_cursor) do
    csv = acc.batches |> Enum.reverse() |> Enum.concat() |> CSV.encode() |> Enum.to_list()
    %{csv: csv, rows: acc.count, next_cursor: next_cursor}
  end

  def stream_csv(conn, channel, first_page, org_id, range \\ @no_range) do
    header_row = [@csv_headers] |> CSV.encode() |> Enum.to_list()

    with {:ok, conn} <- send_chunks(conn, header_row),
         {:ok, conn} <- send_page_rows(conn, first_page) do
      if continue?(first_page) do
        stream_csv_pages(conn, channel, org_id, range, first_page.next_page_token)
      else
        conn
      end
    else
      {:error, conn} ->
        Logger.error("Audit CSV export failed: client disconnected during initial send")
        conn
    end
  end

  defp stream_csv_pages(conn, channel, org_id, range, page_token) do
    case fetch_page(channel, org_id, range, page_token) do
      {:ok, response} ->
        if response.next_page_token == page_token do
          Logger.error(
            "Audit CSV export aborted: pagination did not advance (token=#{inspect(page_token)})"
          )

          raise "audit_csv_export_pagination_stalled"
        end

        case send_page_rows(conn, response) do
          {:ok, conn} ->
            if continue?(response) do
              stream_csv_pages(conn, channel, org_id, range, response.next_page_token)
            else
              conn
            end

          {:error, conn} ->
            Logger.error("Audit CSV export failed: client disconnected during data send")
            conn
        end

      {:error, reason} ->
        Logger.error("Audit CSV export failed mid-stream: #{inspect(reason)}")
        raise "audit_csv_export_upstream_failed"
    end
  end

  defp fetch_page(channel, org_id, range, page_token, call_opts \\ []) do
    request =
      InternalApi.Audit.PaginatedListRequest.new(
        org_id: org_id,
        page_size: @csv_page_size,
        page_token: page_token,
        direction: Direction.value(:NEXT),
        from_timestamp: to_proto_timestamp(range.from),
        to_timestamp: to_proto_timestamp(range.to)
      )

    InternalApi.Audit.AuditService.Stub.paginated_list(channel, request, call_opts)
  end

  defp to_proto_timestamp(nil), do: nil

  defp to_proto_timestamp(datetime),
    do: Google.Protobuf.Timestamp.new(seconds: DateTime.to_unix(datetime))

  defp send_page_rows(conn, response) do
    csv_rows =
      response.events
      |> Enum.map(&event_to_csv_row/1)
      |> CSV.encode()
      |> Enum.to_list()

    send_chunks(conn, csv_rows)
  end

  defp continue?(%{next_page_token: token}) when token in ["", nil], do: false
  defp continue?(_), do: true

  defp send_chunks(conn, chunks) do
    Enum.reduce_while(chunks, {:ok, conn}, fn chunk, {:ok, acc} ->
      case Plug.Conn.chunk(acc, chunk) do
        {:ok, conn} -> {:cont, {:ok, conn}}
        {:error, _reason} -> {:halt, {:error, acc}}
      end
    end)
  end

  defp event_to_csv_row(e) do
    [
      Resource.key(e.resource),
      Operation.key(e.operation),
      Medium.key(e.medium),
      e.user_id || "",
      e.username || "",
      e.resource_id || "",
      e.resource_name || "",
      e.ip_address || "",
      e.description || "",
      to_string(e.metadata || ""),
      if(e.timestamp, do: e.timestamp.seconds, else: "")
    ]
  end

  def list_events(org_id, page_token, direction, page_size \\ 30) do
    endpoint = Application.fetch_env!(:front, :audit_grpc_endpoint)

    request =
      InternalApi.Audit.PaginatedListRequest.new(
        org_id: org_id,
        page_size: page_size,
        page_token: page_token,
        direction: direction(direction)
      )

    {:ok, channel} = Front.Grpc.connect(endpoint)
    {:ok, res} = InternalApi.Audit.AuditService.Stub.paginated_list(channel, request)

    {EventsDecorator.decorate(res.events), res.next_page_token, res.previous_page_token}
  end

  def list_stream_logs(org_id, page_token, direction, page_size \\ 10) do
    endpoint = Application.fetch_env!(:front, :audit_grpc_endpoint)

    request =
      InternalApi.Audit.ListStreamLogsRequest.new(
        org_id: org_id,
        page_size: page_size,
        page_token: page_token,
        direction: direction(direction)
      )

    {:ok, channel} = Front.Grpc.connect(endpoint)
    {:ok, res} = InternalApi.Audit.AuditService.Stub.list_stream_logs(channel, request)

    %{logs: res.stream_logs, next_page: res.next_page_token, prev_page: res.previous_page_token}
  end

  defp direction("next"), do: Direction.value(:NEXT)
  defp direction("previous"), do: Direction.value(:PREVIOUS)
  defp direction(_), do: direction("next")
end
