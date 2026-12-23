defmodule PreFlightChecks.GRPC.WireTest do
  @moduledoc """
  Pins the bytes that callers receive. An answer must have every check that is stored,
  exactly as it was stored.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import PreFlightChecks.Wire

  alias InternalApi.PreFlightChecksHub, as: API
  alias PreFlightChecks.EctoRepo

  @organization 0
  @project 1
  @everything 2

  @created 1_600_000_000
  @updated 1_700_000_001

  @ok string(1, "")

  setup do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(EctoRepo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)

    store_organization("both", ~s({"commands": ["o1", "o2"], "secrets": ["s1", "s2"]}))
    store_organization("only-org", ~s({"commands": ["o1"], "secrets": []}))
    agent = ~s({"machine_type": "e1", "os_image": "ubuntu"})
    store_project("both", "p1", ~s({"commands": ["p1"], "secrets": ["s"], "agent": #{agent}}))
    store_project("other", "p2", ~s({"commands": ["p2"], "secrets": [], "agent": null}))

    :ok
  end

  describe "Describe" do
    test "answers with every check that is stored, at each level" do
      both = organization(["o1", "o2"], ["s1", "s2"])
      only_org = organization(["o1"], [])
      p1 = project(["p1"], ["s"], string(1, "e1") <> string(2, "ubuntu"))
      p2 = project(["p2"], [], nil)

      for {level, organization_id, project_id, checks} <- [
            {@organization, "both", "", both},
            {@organization, "both", "p1", both},
            {@organization, "only-org", "p2", only_org},
            {@project, "", "p1", p1},
            {@project, "unknown", "p1", p1},
            {@project, "", "p2", p2},
            {@everything, "both", "p1", both <> p1},
            {@everything, "both", "p2", both <> p2},
            {@everything, "both", "unknown", both},
            {@everything, "only-org", "unknown", only_org},
            {@everything, "unknown", "p1", p1},
            {@everything, "unknown", "p2", p2}
          ] do
        answer = call("Describe", describe_request(level, organization_id, project_id))

        assert answer == %{status: "0", message: "", body: @ok <> string(2, checks)},
               "level #{level}, organization #{organization_id}, project #{project_id}"
      end
    end

    test "says which checks were not found, or which id is missing" do
      for {level, organization_id, project_id, code, message} <- [
            {@organization, "unknown", "p1", 5,
             ~s(Pre-flight check for organization "unknown" was not found)},
            {@project, "both", "unknown", 5,
             ~s(Pre-flight check for project "unknown" was not found)},
            {@everything, "unknown", "none", 5,
             ~s(Pre-flight check for project "none" was not found)},
            {@organization, "", "p1", 3, "organization_id can't be blank"},
            {@project, "both", "", 3, "project_id can't be blank"},
            {@everything, "", "p1", 3, "organization_id can't be blank"},
            {@everything, "both", "", 3, "project_id can't be blank"}
          ] do
        answer = call("Describe", describe_request(level, organization_id, project_id))
        assert answer == refused(code, message)
      end
    end

    test "returns stored blank commands, secrets and agent values unchanged" do
      store_organization("blank", ~s({"commands": ["a", "", "  "], "secrets": ["", " "]}))
      agent = ~s({"machine_type": " ", "os_image": "  "})
      store_project("blank", "blank", ~s({"commands": [""], "secrets": [" "], "agent": #{agent}}))

      checks =
        organization(["a", "", "  "], ["", " "]) <>
          project([""], [" "], string(1, " ") <> string(2, "  "))

      assert call("Describe", describe_request(@everything, "blank", "blank")).body ==
               @ok <> string(2, checks)
    end

    test "reads definitions without optional keys or with unknown ones" do
      store_project("old", "no-secrets", ~s({"commands": ["a"]}))
      store_project("old", "new-key", ~s({"commands": ["a"], "secrets": [], "later": 1}))

      for project_id <- ["no-secrets", "new-key"] do
        assert call("Describe", describe_request(@project, "", project_id)).body ==
                 @ok <> string(2, project(["a"], [], nil))
      end
    end
  end

  describe "Apply" do
    test "stores and returns commands and secrets byte for byte" do
      commands = [
        "checkout",
        "",
        "  ",
        "\n",
        " a \t",
        "\u00a0",
        "echo 'Žöé 日本 🚀'",
        ~s({"a": "\\n"})
      ]

      secrets = ["", " ", " s "]

      answer = call("Apply", apply_request(@organization, "new", "", commands, secrets))
      assert %{status: "0", body: @ok <> checks} = answer
      assert [{2, checks}] = fields(checks)
      assert [{1, stored}] = fields(checks)
      assert values(stored, 1) == commands
      assert values(stored, 2) == secrets
      assert values(stored, 4) == ["requester"]

      answer = call("Apply", apply_request(@project, "new", "new", commands, secrets))
      assert %{status: "0", body: @ok <> checks} = answer
      assert [{2, checks}] = fields(checks)
      assert [{2, stored}] = fields(checks)
      assert values(stored, 1) == commands
      assert values(stored, 2) == secrets
      assert values(stored, 3) == ["requester"]

      for table <- ["organization_pre_flight_checks", "project_pre_flight_checks"] do
        assert %{rows: [[stored_commands, stored_secrets]]} =
                 EctoRepo.query!("""
                 SELECT definition->'commands', definition->'secrets' FROM #{table}
                 WHERE organization_id = 'new'
                 """)

        assert stored_commands == commands
        assert stored_secrets == secrets
      end
    end

    test "stores the same JSON keys as before" do
      call("Apply", apply_request(@organization, "new", "", ["a"], []))
      call("Apply", apply_request(@project, "new", "plain", ["a"], ["s"]))
      agent = string(6, string(1, "e1") <> string(2, " "))
      call("Apply", apply_request(@project, "new", "agent", ["a"], ["s"], agent))

      assert stored("organization_pre_flight_checks", "organization_id = 'new'") ==
               ~s({"secrets": [], "commands": ["a"]})

      assert stored("project_pre_flight_checks", "project_id = 'plain'") ==
               ~s({"agent": null, "secrets": ["s"], "commands": ["a"]})

      assert stored("project_pre_flight_checks", "project_id = 'agent'") ==
               ~s({"agent": {"os_image": " ", "machine_type": "e1"}, ) <>
                 ~s("secrets": ["s"], "commands": ["a"]})
    end

    test "replaces the definition and keeps the time of creation" do
      call("Apply", apply_request(@project, "both", "p1", ["replaced"], []))

      assert %{body: @ok <> checks} = call("Describe", describe_request(@project, "", "p1"))
      assert [{2, checks}] = fields(checks)
      assert [{2, stored}] = fields(checks)
      assert values(stored, 1) == ["replaced"]
      assert values(stored, 2) == []
      assert values(stored, 6) == []
      assert values(stored, 4) == [int(1, @created)]
      assert [updated_at] = values(stored, 5)
      assert [{1, seconds}] = fields(updated_at)
      assert_in_delta seconds, System.os_time(:second), 30
    end

    test "refuses a definition without commands, a blank requester and an agent without a type" do
      no_commands = "commands should have at least 1 item(s)"

      assert call("Apply", apply_request(@organization, "new", "", [], ["s"])) ==
               refused(3, no_commands)

      assert call("Apply", apply_request(@project, "new", "new", [], [])) ==
               refused(3, no_commands)

      for requester <- ["", "  "] do
        request =
          int(1, @project) <>
            string(2, "new") <>
            string(3, "new") <>
            string(4, requester) <> string(5, string(2, string(1, "a")))

        assert call("Apply", request) == refused(3, "requester_id can't be blank")
      end

      for agent <- ["", string(1, " "), string(2, "ubuntu")] do
        assert call("Apply", apply_request(@project, "new", "new", ["a"], [], string(6, agent))) ==
                 refused(3, "machine_type can't be blank")
      end

      assert call("Apply", int(1, @everything)) ==
               refused(3, "level EVERYTHING is not supported")

      assert %{rows: [[0]]} =
               EctoRepo.query!(
                 "SELECT count(*) FROM project_pre_flight_checks WHERE project_id = 'new'"
               )
    end

    test "accepts definitions of several megabytes" do
      checks = %API.ProjectPFC{commands: [String.duplicate("x", 6_000_000)]}

      request = %API.ApplyRequest{
        level: :PROJECT,
        organization_id: "new",
        project_id: "large",
        requester_id: "requester",
        pre_flight_checks: %API.PreFlightChecks{project_pfc: checks}
      }

      {:ok, channel} = GRPC.Stub.connect("localhost:50051", adapter: GRPC.Client.Adapters.Mint)
      assert {:ok, response} = API.PreFlightChecksService.Stub.apply(channel, request)
      assert response.status.code == :OK
      assert response.pre_flight_checks.project_pfc.commands == checks.commands
      GRPC.Stub.disconnect(channel)

      assert %{rows: [[6_000_000]]} =
               EctoRepo.query!("""
               SELECT length(definition->'commands'->>0) FROM project_pre_flight_checks
               WHERE project_id = 'large'
               """)
    end
  end

  describe "Destroy" do
    test "removes only the named checks and traces the request as it came in" do
      request = int(1, @project) <> string(3, "p1") <> string(4, " ")
      assert call("Destroy", request) == %{status: "0", message: "", body: @ok}
      assert call("Destroy", request) == %{status: "0", message: "", body: @ok}

      assert %{rows: [["p2"]]} =
               EctoRepo.query!("SELECT project_id FROM project_pre_flight_checks")

      request = string(2, "both") <> string(4, "requester")
      assert call("Destroy", request) == %{status: "0", message: "", body: @ok}

      assert %{rows: [["only-org"]]} =
               EctoRepo.query!("SELECT organization_id FROM organization_pre_flight_checks")

      assert %{rows: traces} =
               EctoRepo.query!("""
               SELECT organization_id, project_id, requester_id, level, status
               FROM destroy_request_traces
               """)

      assert Enum.sort(traces) ==
               Enum.sort([
                 [nil, "p1", " ", 2, 2],
                 [nil, "p1", " ", 2, 2],
                 ["both", nil, "requester", 1, 2]
               ])
    end

    test "refuses a missing id, a missing requester and the level for everything" do
      for {request, message} <- [
            {string(4, "r"), "organization_id can't be blank"},
            {string(2, "both"), "requester_id can't be blank"},
            {int(1, @project) <> string(4, "r"), "project_id can't be blank"},
            {int(1, @project) <> string(3, "p1"), "requester_id can't be blank"},
            {int(1, @everything), "level EVERYTHING is not supported"}
          ] do
        assert call("Destroy", request) == refused(3, message)
      end
    end
  end

  test "an unknown level or an unreadable request is an error, never an answer without checks" do
    ids = string(2, "both") <> string(3, "p1")

    for method <- ["Describe", "Apply", "Destroy"], level <- [3, 7] do
      assert call(method, int(1, level) <> ids) ==
               %{status: "2", message: "Internal Server Error", body: nil}
    end

    for request <- [int(1, -1) <> ids, <<0xFF, 0xFF>>, string(1, "text"), string(2, <<0xFF>>)] do
      assert %{status: status, body: nil} = call("Describe", request)
      # Unknown or internal, depending on where the server finds the mistake.
      assert status in ["2", "13"]
    end
  end

  test "requests log what they did" do
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log(fn ->
        call("Apply", apply_request(@organization, "new", "", ["a"], []))
        call("Apply", apply_request(@project, "new", "new", ["a"], []))
        call("Apply", apply_request(@project, "new", "bad", [], []))
        call("Destroy", string(2, "new") <> string(4, "r"))
        call("Destroy", int(1, @project) <> string(3, "new") <> string(4, "r"))
      end)

    assert log =~ ~s([info] Successfully created pre-flight check for organization "new")
    assert log =~ ~s([info] Successfully created pre-flight check for project "new")
    assert log =~ ~s([error] Unable to create pre-flight check for project "bad": #Ecto.Changeset)
    assert log =~ ~s([info] Successfully deleted pre-flight check for organization "new")
    assert log =~ ~s([info] Successfully deleted pre-flight check for project "new")
  end

  describe "the health check" do
    @check "/grpc.health.v1.Health/Check"

    test "answers that the service is serving" do
      for request <- ["", string(1, "any")] do
        assert call_path(@check, request) == %{status: "0", message: "", body: int(1, 1)}
      end
    end

    test "leaves no connection and no process behind" do
      for _ <- 1..5, do: call_path(@check, "")
      Process.sleep(300)
      before = {connections(), length(Process.list())}

      for _ <- 1..30, do: call_path(@check, "")
      Process.sleep(300)
      {connections, processes} = {connections(), length(Process.list())}

      assert connections <= elem(before, 0)
      assert_in_delta processes, elem(before, 1), 10
    end
  end

  defp connections do
    Enum.count(Port.list(), fn port ->
      match?({:ok, {_address, 50_051}}, :inet.peername(port))
    end)
  end

  defp describe_request(level, organization_id, project_id),
    do: int(1, level) <> string(2, organization_id) <> string(3, project_id)

  defp apply_request(level, organization_id, project_id, commands, secrets, agent \\ "") do
    checks = repeated(1, commands) <> repeated(2, secrets) <> agent
    field = if level == @organization, do: 1, else: 2

    describe_request(level, organization_id, project_id) <>
      string(4, "requester") <> string(5, string(field, checks))
  end

  defp repeated(field, values), do: Enum.map_join(values, &string(field, &1))

  defp values(message, field), do: for({^field, value} <- fields(message), do: value)

  defp refused(code, message),
    do: %{status: "0", message: "", body: string(1, int(1, code) <> string(2, message))}

  defp organization(commands, secrets) do
    times = string(5, int(1, @created)) <> string(6, int(1, @updated))
    string(1, repeated(1, commands) <> repeated(2, secrets) <> string(4, "stored") <> times)
  end

  defp project(commands, secrets, agent) do
    times = string(4, int(1, @created)) <> string(5, int(1, @updated))
    agent = if agent, do: string(6, agent), else: ""

    string(
      2,
      repeated(1, commands) <> repeated(2, secrets) <> string(3, "stored") <> times <> agent
    )
  end

  defp store_organization(organization_id, definition) do
    EctoRepo.query!("""
    INSERT INTO organization_pre_flight_checks
      (id, organization_id, requester_id, definition, inserted_at, updated_at)
    VALUES ('#{UUID.uuid4()}', '#{organization_id}', 'stored', '#{definition}',
      to_timestamp(#{@created}) AT TIME ZONE 'UTC', to_timestamp(#{@updated}) AT TIME ZONE 'UTC')
    """)
  end

  defp store_project(organization_id, project_id, definition) do
    EctoRepo.query!("""
    INSERT INTO project_pre_flight_checks
      (id, organization_id, project_id, requester_id, definition, inserted_at, updated_at)
    VALUES ('#{UUID.uuid4()}', '#{organization_id}', '#{project_id}', 'stored', '#{definition}',
      to_timestamp(#{@created}) AT TIME ZONE 'UTC', to_timestamp(#{@updated}) AT TIME ZONE 'UTC')
    """)
  end

  defp stored(table, condition) do
    %{rows: [[definition]]} =
      EctoRepo.query!("SELECT definition::text FROM #{table} WHERE #{condition}")

    definition
  end
end
