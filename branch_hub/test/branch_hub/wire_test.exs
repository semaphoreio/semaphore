defmodule BranchHub.Wire.Test do
  use BranchHub.RepoCase

  import BranchHub.Wire

  alias BranchHub.Model.Branches

  @project "11111111-1111-4111-8111-111111111111"
  @other_project "22222222-2222-4222-8222-222222222222"
  @repository "99999999-9999-4999-8999-999999999999"
  @unknown_id "77777777-7777-4777-8777-777777777777"

  @ok string(1, "")

  describe "describe" do
    test "sends every field of a pull request, twice: on its own and inside the branch" do
      insert(%{
        id: id(1),
        name: "pull-request-42",
        display_name: "Fix the thing",
        pull_request_number: 42,
        pull_request_name: "Fix it",
        ref_type: "pull-request",
        archived_at: ~U[2024-01-05 10:00:00Z]
      })

      archived = int(1, 1_704_448_800)

      branch =
        string(2, id(1)) <>
          string(3, "pull-request-42") <>
          string(4, @project) <>
          string(7, "42") <>
          string(8, "Fix it") <>
          int(9, 2) <>
          string(10, archived) <>
          string(11, "Fix the thing")

      answer = call("Describe", string(1, id(1)))

      assert answer.status == "0"

      assert fields(answer.body) == [
               {1, ""},
               {2, id(1)},
               {3, "pull-request-42"},
               {4, @project},
               {7, "42"},
               {8, "Fix it"},
               {9, 2},
               {10, archived},
               {11, "Fix the thing"},
               {12, branch}
             ]
    end

    test "leaves out the fields that have no value" do
      insert(%{id: id(1), name: "master", display_name: nil, ref_type: "branch"})

      branch = string(2, id(1)) <> string(3, "master") <> string(4, @project)

      assert fields(call("Describe", string(1, id(1))).body) == [
               {1, ""},
               {2, id(1)},
               {3, "master"},
               {4, @project},
               {12, branch}
             ]
    end

    test "maps the stored type, and a type it doesn't know is a branch" do
      for {stored, sent} <- [
            {"branch", nil},
            {"tag", 1},
            {"pull-request", 2},
            {"something-else", nil},
            {nil, nil}
          ] do
        name = "type #{inspect(stored)}"
        insert(%{name: name, display_name: name, ref_type: stored})
        answer = call("Describe", string(2, name) <> string(3, @project))

        assert {stored, field(answer.body, 9)} == {stored, sent}
      end
    end

    test "cuts the prefix of a tag once" do
      insert(%{name: "refs/tags/refs/tags/v1", ref_type: "tag"})
      answer = call("Describe", string(2, "refs/tags/refs/tags/v1") <> string(3, @project))

      assert field(answer.body, 6) == "refs/tags/v1"
    end

    test "drops the fraction of the archive time, also before 1970" do
      for {stored, seconds} <- [
            {"2024-01-05 10:00:00.999999", 1_704_448_800},
            {"1970-01-01 00:00:00", nil},
            {"1969-12-31 23:59:58", 18_446_744_073_709_551_614}
          ] do
        insert(%{name: stored})
        set_archived_at(stored, stored)
        answer = call("Describe", string(2, stored) <> string(3, @project))
        expected = if seconds, do: [{1, seconds}], else: []

        assert {stored, fields(field(answer.body, 10))} == {stored, expected}
      end
    end

    test "explains what is wrong with the request" do
      required = "Either 'branch_id' or 'project_id' and 'branch_name' parameters are required."

      for {request, message} <- [
            {"", required},
            {string(2, "master"), required},
            {string(3, @project), required},
            {string(1, "nope"), ~s({:not_found, "Branch with id: 'nope' not found."})},
            {string(1, @unknown_id), "Branch with id: '#{@unknown_id}' not found."},
            {string(2, "x") <> string(3, "nope"),
             ~s({:not_found, "Branch for Project with id: 'nope' not found."})},
            {string(2, "x") <> string(3, @project),
             "Branch with name: 'x' in Project with id: '#{@project}' not found."}
          ] do
        assert call("Describe", request) == bad_param(message)
      end
    end
  end

  describe "list" do
    setup do
      for {n, name, type, archived_at} <- [
            {1, "master", "branch", nil},
            {2, "mad", "tag", nil},
            {3, "100%", "branch", nil},
            {4, "a_b", "branch", nil},
            {5, "a\\b", "pull-request", nil},
            {6, "ÑANDÚ", "branch", nil},
            {7, "master-old", "branch", ~U[2024-01-05 10:00:00Z]}
          ] do
        insert(%{
          id: id(n),
          name: name,
          display_name: name,
          ref_type: type,
          archived_at: archived_at,
          used_at: DateTime.add(~U[2024-02-01 00:00:00Z], -n, :second)
        })
      end

      insert(%{id: id(8), name: "never used", display_name: "never used", used_at: nil})
      insert(%{id: id(9), name: "master", display_name: "master", project_id: @other_project})
      :ok
    end

    test "filters by project, archive flag and type" do
      for {request, expected} <- [
            {"", [1, 2, 3, 4, 5, 6, 8]},
            {int(4, 0), [1, 2, 3, 4, 5, 6, 8]},
            {int(4, 1), [1, 2, 3, 4, 5, 6, 7, 8]},
            {int(5, 0), [1, 3, 4, 6, 8]},
            {int(5, 1), [2]},
            {int(5, 2), [5]},
            {int(5, 1) <> int(5, 2), [2, 5]},
            {string(5, <<1, 2>>), [2, 5]},
            {int(5, 2) <> int(5, 2), [5]}
          ] do
        assert {request, listed(request)} == {request, expected}
      end
    end

    test "matches the name anywhere, without case, and with wildcards as the database reads them" do
      for {name, expected} <- [
            {"ma", [1, 2]},
            {"mas", [1]},
            {"MAS", [1]},
            {"%", [1, 2, 3, 4, 5, 6, 8]},
            {"100%", [3]},
            {"a_b", [4, 5]},
            {"_b", [4, 5]},
            {"a\\b", []},
            {"a\\\\b", [5]},
            {"\\", [3]},
            {"ñan", [6]},
            {"nothing", []}
          ] do
        assert {name, listed(string(6, name))} == {name, expected}
      end
    end

    test "pages: a page past the end is the last one, zero and negative are the defaults" do
      for {page, size, ids, number, sent_size, pages} <- [
            {1, 3, [1, 2, 3], 1, 3, 3},
            {2, 3, [4, 5, 6], 2, 3, 3},
            {3, 3, [8], 3, 3, 3},
            {99, 3, [8], 3, 3, 3},
            {0, 3, [1, 2, 3], 1, 3, 3},
            {-1, 3, [1, 2, 3], 1, 3, 3},
            {1, 0, [1, 2, 3, 4, 5, 6, 8], 1, 100, 1},
            {1, -5, [1, 2, 3, 4, 5, 6, 8], 1, 100, 1},
            {1, 2_147_483_647, [1, 2, 3, 4, 5, 6, 8], 1, 2_147_483_647, 1},
            {2_147_483_647, 2_147_483_647, [1, 2, 3, 4, 5, 6, 8], 1, 2_147_483_647, 1}
          ] do
        body = call("List", string(1, @project) <> int(2, page) <> int(3, size)).body
        paging = for n <- 3..6, do: field(body, n)

        assert {page, size, ids(body), paging} == {page, size, ids, [number, sent_size, 7, pages]}
      end
    end

    test "nothing found is one empty page" do
      assert call("List", string(1, @unknown_id)).body ==
               @ok <> int(3, 1) <> int(4, 100) <> int(6, 1)
    end

    test "refuses a broken project id" do
      assert call("List", string(1, "asd")) ==
               bad_param(~s({:not_found, "Invalid value of field project_id: 'asd'."}))
    end
  end

  describe "find_or_create" do
    test "creates a branch of each type and returns it" do
      for {type, sent, stored} <- [
            {"", nil, "branch"},
            {int(5, 0), nil, "branch"},
            {int(5, 1), 1, "tag"},
            {int(5, 2), 2, "pull-request"}
          ] do
        name = "new #{stored} #{byte_size(type)}"
        answer = call("FindOrCreate", new_branch(name) <> type)
        assert [{1, ""}, {2, branch}] = fields(answer.body)

        assert [{2, id}, {3, ^name}, {4, @project} | rest] = fields(branch)
        assert rest == if(sent, do: [{9, sent}, {11, name}], else: [{11, name}])
        assert %Branches{ref_type: ^stored, archived_at: nil} = Repo.get(Branches, id)
      end
    end

    test "an existing branch keeps its id and creation time, and every other column is replaced" do
      created = ~N[2020-02-02 02:02:02]

      insert(%{
        id: id(1),
        name: "pull-request-42",
        display_name: "old title",
        pull_request_number: 42,
        pull_request_name: "old title",
        pull_request_mergeable: true,
        ref_type: "pull-request",
        archived_at: ~U[2024-01-05 10:00:00Z],
        used_at: ~U[2024-01-05 10:00:00Z],
        inserted_at: created,
        updated_at: created
      })

      request =
        string(1, @project) <>
          string(2, @repository) <>
          string(3, "pull-request-42") <>
          string(4, "new title") <>
          int(5, 1) <> string(6, "new title") <> int(7, 43)

      answer = call("FindOrCreate", request)

      branch =
        string(2, id(1)) <>
          string(3, "pull-request-42") <>
          string(4, @project) <> int(9, 1) <> string(11, "new title")

      assert fields(answer.body) == [{1, ""}, {2, branch}]

      assert [row] = Repo.all(Branches)
      assert row.id == id(1)
      assert row.inserted_at == created
      assert row.display_name == "new title"
      assert row.ref_type == "tag"
      assert row.archived_at == nil
      assert row.pull_request_number == nil
      assert row.pull_request_name == nil
      assert row.pull_request_mergeable == nil
      assert DateTime.diff(DateTime.utc_now(), row.used_at) < 60
      assert NaiveDateTime.diff(NaiveDateTime.utc_now(), row.updated_at) < 60
    end

    test "refuses broken ids" do
      for {request, field} <- [
            {string(1, "asd"), "project_id"},
            {string(1, @project) <> string(2, "asd"), "repository_id"}
          ] do
        assert call("FindOrCreate", request) ==
                 bad_param(~s({:not_found, "Invalid value of field #{field}: 'asd'."}))
      end
    end

    test "a request without a name, or with a blank one, gets the validation errors" do
      ids = string(1, @project) <> string(2, @repository)
      blank = ~s(can't be blank", [validation: :required]})

      for {request, errors} <- [
            {ids <> string(3, "   ") <> string(4, "x"), ~s(errors: [name: {"#{blank}])},
            {ids <> string(3, "x") <> string(4, "   "), ~s(errors: [display_name: {"#{blank}])}
          ] do
        text = error_text(call("FindOrCreate", request))

        assert text =~ "#Ecto.Changeset<action: :insert, changes: %{"
        assert text =~ errors
        assert text =~ "data: #BranchHub.Model.Branches<>, valid?: false"
      end

      assert Repo.aggregate(Branches, :count) == 0
    end

    test "an error of the database is returned as text" do
      name = String.duplicate("n", 300)
      text = error_text(call("FindOrCreate", new_branch(name)))

      assert text =~ "%Postgrex.Error{"
      assert text =~ "code: :string_data_right_truncation"
      assert text =~ ~s(message: "value too long for type character varying(255\)")
      assert text =~ ~s(pg_code: "22001")
    end
  end

  describe "archive" do
    test "archives a branch and answers without data" do
      insert(%{id: id(1), name: "master", updated_at: ~N[2020-02-02 02:02:02]})

      assert call("Archive", string(1, id(1))) == ok(@ok)

      row = Repo.get(Branches, id(1))
      assert DateTime.diff(DateTime.utc_now(), row.archived_at) < 60
      assert row.updated_at == ~N[2020-02-02 02:02:02]
    end

    test "explains what is wrong with the request" do
      for {request, message} <- [
            {"", "Branch ID is required."},
            {string(1, "nope"), ~s({:not_found, "Branch with id: 'nope' not found."})},
            {string(1, @unknown_id), "Branch with id: '#{@unknown_id}' not found."}
          ] do
        assert call("Archive", request) == bad_param(message)
      end
    end
  end

  test "filter answers with an empty message" do
    assert call("Filter", string(1, @project) <> string(2, "mas")) == ok("")
  end

  test "a type number that no version of the API has is an error, and it comes quickly" do
    insert(%{name: "master"})

    for {method, request} <- [
          {"List", string(1, @project) <> int(5, 7)},
          {"List", string(1, @project) <> int(5, 0) <> int(5, 7)},
          {"FindOrCreate", new_branch("x") <> int(5, 7)}
        ] do
      assert %{status: "2", body: nil} = call(method, request)
    end

    assert Repo.aggregate(Branches, :count) == 1
  end

  test "the health check says that the service is serving" do
    for service <- ["", string(1, "InternalApi.Branch.BranchService")] do
      assert call_path("/grpc.health.v1.Health/Check", service) == ok(int(1, 1))
    end
  end

  # Helpers

  defp ok(body), do: %{status: "0", message: "", body: body}

  defp bad_param(message), do: ok(string(1, int(1, 1) <> string(2, message)))

  defp error_text(%{status: "0", body: body}) do
    assert [{1, status}] = fields(body)
    assert [{1, 1}, {2, text}] = fields(status)
    text
  end

  defp new_branch(name) do
    string(1, @project) <> string(2, @repository) <> string(3, name) <> string(4, name)
  end

  defp listed(filters) do
    ids(call("List", string(1, @project) <> filters).body)
  end

  defp ids(body) do
    for {2, branch} <- fields(body) do
      field(branch, 2) |> String.slice(-2, 2) |> String.to_integer()
    end
  end

  defp field(body, number) do
    case List.keyfind(fields(body), number, 0) do
      {^number, value} -> value
      nil -> nil
    end
  end

  defp id(n), do: "00000000-0000-4000-8000-0000000000#{String.pad_leading("#{n}", 2, "0")}"

  defp insert(attributes) do
    defaults = %{project_id: @project, display_name: "a branch", ref_type: "branch"}
    Repo.insert!(struct!(Branches, Map.merge(defaults, attributes)))
  end

  defp set_archived_at(name, timestamp) do
    Repo.query!("UPDATE branches SET archived_at = $1::text::timestamp WHERE name = $2", [
      timestamp,
      name
    ])
  end
end
