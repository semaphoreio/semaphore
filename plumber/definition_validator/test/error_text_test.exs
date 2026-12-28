defmodule DefinitionValidator.ErrorTextTest do
  use ExUnit.Case, async: true

  alias DefinitionValidator.ErrorText

  defmodule Reply do
    use Protobuf, syntax: :proto3

    field :text, 1, type: :string
    field :parts, 2, repeated: true, type: Reply
  end

  @texts [
    {"text \"quoted\" and 'quoted' \n \#{} žć", ~S|"text \"quoted\" and 'quoted' \n \#{} žć"|},
    {String.to_charlist("doesn't \"match\" \\ \n"), ~S|'doesn\'t "match" \\ \n'|},
    {[80, 90], "'PZ'"},
    {[1, 80], "[1, 80]"},
    {[381], "[381]"},
    {[], "[]"},
    {{}, "{}"},
    {{:expected_map, [1, "a", nil, true, 2.5, 1.0e30, :"a b"]},
     ~S|{:expected_map, [1, "a", nil, true, 2.5, 1.0e30, :"a b"]}|},
    {%{"b" => [97], "a" => %{"c" => {~c"d", ~c"e"}}}, ~S|%{"a" => %{"c" => {'d', 'e'}}, "b" => 'a'}|},
    {%{}, "%{}"},
    {%{b: ~c"d", a: 1, "a b": nil}, ~S|%{a: 1, "a b": nil, b: 'd'}|},
    {%{2 => :b, nil => 3, "a" => 4}, ~S|%{2 => :b, nil => 3, "a" => 4}|},
    {%FunctionClauseError{module: :parser, function: :read, arity: 2},
     "%FunctionClauseError{args: nil, arity: 2, clauses: nil, function: :read, kind: nil, module: :parser}"},
    {%RuntimeError{message: ~c"text"}, "%RuntimeError{message: 'text'}"},
    {~D[2026-01-02], "~D[2026-01-02]"},
    {[a: 1], "[a: 1]"},
    {[1 | 2], "[1 | 2]"},
    {<<255, 1>>, "<<255, 1>>"},
    {[{"Type mismatch. Expected Array but got Integer.", "#/blocks"}],
     ~S|[{"Type mismatch. Expected Array but got Integer.", "#/blocks"}]|}
  ]

  test "charlists are in single quotes, also inside of other terms" do
    for {term, text} <- @texts do
      assert ErrorText.format(term) == text
    end
  end

  test "messages of other services show only their own fields" do
    reply = %Reply{text: "a", parts: [%Reply{text: ~c"b"}]}

    assert ErrorText.format({:error, reply}) ==
             "{:error, %#{inspect(Reply)}{parts: [%#{inspect(Reply)}{parts: [], text: 'b'}], text: \"a\"}}"
  end

  test "long errors are cut after 50 elements, no matter how large the elements are" do
    errors = for index <- 1..60, do: {"Type mismatch.", "#/blocks/#{index}", {1, 2, 3}}
    shown = Enum.map_join(1..50, ", ", &~s({"Type mismatch.", "#/blocks/#{&1}", {1, 2, 3}}))

    assert "[" <> text = ErrorText.format(errors)
    # The last elements are left out piece by piece
    assert String.starts_with?(text, String.slice(shown, 0, 2_000))
    assert String.ends_with?(text, ~S|{...}, ...]|)

    assert ErrorText.format(Enum.map(1..51, fn _ -> 1 end)) ==
             "[" <> String.duplicate("1, ", 50) <> "...]"
  end

  test "exceptions have the texts of older versions" do
    raised = fn fun ->
      try do
        fun.()
      rescue
        error -> ErrorText.message(error)
      end
    end

    assert raised.(fn -> :erlang.list_to_atom(Enum.concat([0x432], [:a])) end) == "argument error"
    assert raised.(fn -> raise ArgumentError, "too long" end) == "too long"

    assert ErrorText.message(%BadBooleanError{operator: "or", term: []}) ==
             ~s(expected a boolean on left-side of "or", got: [])
  end
end
