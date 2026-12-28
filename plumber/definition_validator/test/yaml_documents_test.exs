defmodule DefinitionValidator.YamlDocumentsTest do
  @moduledoc """
  How pipeline files are read. The values decide what runs, and the errors are stored with the
  pipeline and shown to users.
  """
  use ExUnit.Case, async: true

  alias DefinitionValidator.YamlStringParser

  @documents [
    # Numbers
    {"a: 1\nb: -7\nc: +3\nd: 010\ne: 0o10\nf: 0x1F\ng: 09",
     %{"a" => 1, "b" => -7, "c" => 3, "d" => 10, "e" => 8, "f" => 31, "g" => 9}},
    {"a: 1_000\nb: 0b101\nc: 0o9\nd: 1.2.3\ne: 1e400",
     %{"a" => "1_000", "b" => "0b101", "c" => "0o9", "d" => "1.2.3", "e" => "1e400"}},
    {"a: 1.5\nb: .5\nc: 1e3\nd: 1.\ne: 1.20\nf: .inf\ng: -.inf\nh: .nan",
     %{"a" => 1.5, "b" => 0.5, "c" => 1.0e3, "d" => 1.0, "e" => 1.2, "f" => :"+inf"}
     |> Map.merge(%{"g" => :"-inf", "h" => :nan})},
    {"a: 9223372036854775808123", %{"a" => 9_223_372_036_854_775_808_123}},
    {"version: v1.0\nb: 1.0\nc: 22.04\nd: 3.10.4\ne: 20.x",
     %{"version" => "v1.0", "b" => 1.0, "c" => 22.04, "d" => "3.10.4", "e" => "20.x"}},
    # Only these are booleans or nothing
    {"a: true\nb: True\nc: FALSE\nd: yes\ne: on\nf: off\ng: no\nh: y\ni: tRue",
     %{"a" => true, "b" => true, "c" => false, "d" => "yes", "e" => "on", "f" => "off"}
     |> Map.merge(%{"g" => "no", "h" => "y", "i" => "tRue"})},
    {"a: null\nb: ~\nc:\nd: Null\ne: \"\"\nf: nULL",
     %{"a" => nil, "b" => nil, "c" => nil, "d" => nil, "e" => "", "f" => "nULL"}},
    {"a: 2020-01-01\nb: 12:30:45\nc: 1:2",
     %{"a" => "2020-01-01", "b" => "12:30:45", "c" => "1:2"}},
    # The version of YAML in the file doesn't change that
    {"%YAML 1.1\n---\na: 010\nb: yes\nc: 0o10", %{"a" => 10, "b" => "yes", "c" => 8}},
    {"%YAML 1.2\n---\na: 010\nb: yes\nc: 0o10", %{"a" => 10, "b" => "yes", "c" => 8}},
    # Text
    {"a: 'it''s'\nb: \"\\t\\n\\u017e\\x41\\0\"\nc: a#b\nd: a #b\ne: \"a\\\n  b\"\nf: a\n  b\n\n  c",
     %{"a" => "it's", "b" => "\t\nžA\0", "c" => "a#b", "d" => "a", "e" => "ab", "f" => "a b\nc"}},
    {"a: |\n  one\n   two\n\n  three\nb: |-\n  one\nc: |+\n  one\n\nd: >\n  one\n  two\n\n  three\ne: |2\n    one\n",
     %{"a" => "one\n two\n\nthree\n", "b" => "one", "c" => "one\n\n", "d" => "one two\nthree\n"}
     |> Map.put("e", "  one\n")},
    {"a: žćš\nключ: значение\nc: \"🚀\"\nd: 🚀 日本",
     %{"a" => "žćš", "ключ" => "значение", "c" => "🚀", "d" => "🚀 日本"}},
    {"a: @b\nb: `c`\nc: %d\nd: ?e\ne: -f\nf: \"\\q\"\ng: =",
     %{"a" => "@b", "b" => "`c`", "c" => "%d", "d" => "?e", "e" => "-f", "f" => "q", "g" => "="}},
    {"a: \"{{b}}\"\nb: ${{ c }}\nc: \"%{{d}}\"", %{"a" => "{{b}}", "b" => "${{ c }}", "c" => "%{{d}}"}},
    {"\uFEFFa: 1\r\nb:\r\n  - x\r\n  - |\r\n    one\r\n    two\r\n",
     %{"a" => 1, "b" => ["x", "one\ntwo\n"]}},
    # Commands
    {"commands:\n  - echo \"a: $B\" && make\n  - |\n    if true; then\n    \texit 1\n    fi\n  - 'echo a: b'",
     %{"commands" => [%{"echo \"a" => "$B\" && make"}, "if true; then\n\texit 1\nfi\n", "echo a: b"]}},
    # Keys. The first of two equal ones counts, and "<<" is a key like others.
    {"1: a\n2.5: b\ntrue: c", %{1 => "a", 2.5 => "b", true => "c"}},
    {"a: 1\nb: 2\na: 3", %{"a" => 1, "b" => 2}},
    {"jobs:\n  - name: a\n    commands: [x]\n    commands: [y]",
     %{"jobs" => [%{"name" => "a", "commands" => ["x"]}]}},
    {"? - a\n  - b\n: 1", %{["a", "b"] => 1}},
    {"base: &base\n  a: 1\n  c: 2\nx:\n  <<: *base\n  a: 3",
     %{"base" => %{"a" => 1, "c" => 2}, "x" => %{"<<" => %{"a" => 1, "c" => 2}, "a" => 3}}},
    {"base: &base\n  a: 1\nx:\n  a: 3\n  <<: [*base, *base]",
     %{"base" => %{"a" => 1}, "x" => %{"<<" => [%{"a" => 1}, %{"a" => 1}], "a" => 3}}},
    {"x: &a\n  - 1\ny: *a\nz: &a 2\nw: *a", %{"x" => [1], "y" => [1], "z" => 2, "w" => 2}},
    # Lists and maps
    {"a:\n- 1\n- 2\nb: 3", %{"a" => [1, 2], "b" => 3}},
    {"- - a\n  - b\n- - c\n-\n", [["a", "b"], ["c"], nil]},
    {"a: {b: [1, {c: d}], e: 'f', g: }\nh: [a, b,]\ni: []\nj: {}\nk: {l, m: 1}\nn: [o: p]",
     %{"a" => %{"b" => [1, %{"c" => "d"}], "e" => "f", "g" => nil}, "h" => ["a", "b"], "i" => []}
     |> Map.merge(%{"j" => %{}, "k" => %{"l" => nil, "m" => 1}, "n" => [%{"o" => "p"}]})},
    {"a: {url: http://a.b/c?d=e#f}\nb: [http://a:80/b]",
     %{"a" => %{"url" => "http://a.b/c?d=e#f"}, "b" => ["http://a:80/b"]}},
    {"a:\n\tb: 1", %{"a" => nil, "b" => 1}},
    {"a:\tb\t\n\t\nc:\n  -\td", %{"a" => "b", "c" => ["d"]}},
    # Tags
    {"a: !!str 123\nb: !!int \"3\"\nc: !!float 3\nd: ! 12",
     %{"a" => "123", "b" => 3, "c" => 3.0, "d" => "12"}},
    # Whole files. The last document counts.
    {"", %{}},
    {"# only\n", %{}},
    {"---\n...\n", %{}},
    {"text", "text"},
    {"a: 1\n---\nb: 2", %{"b" => 2}},
    {"a: 1\n---\n", %{}}
  ]

  @errors [
    {"foo: 123\n  bar: \"baz\"", ~c"Block mapping value not allowed here", 2, 6},
    {"a: b: c", ~c"Block mapping value not allowed here", 1, 5},
    {"a: -\n", ~c"Block sequence entry not allowed here", 1, 4},
    {"a:\n    b: 1\n  c: 2",
     ~c"Unexpected \"yamerl_collection_start\" token following a \"yamerl_collection_end\" token", 3, 3},
    {"a: \"b\n", ~c"Unexpected end-of-stream while parsing flow scalar", 2, 1},
    {"a: 'b\n", ~c"Unexpected end-of-stream while parsing flow scalar", 2, 1},
    {"a: ]", ~c"The sequence closing character doesn't match any opening character", 1, 4},
    {"a: *x", ~c"No anchor corresponds to alias \"x\"", 1, 4},
    {"a: |x\n  b", ~c"Invalid character in block scalar header", 1, 5},
    {"a: !custom x", ~c"Tag \"!custom\" unrecognized by any module", 1, 4},
    {"a: !!int abc", ~c"Invalid integer", 1, 10},
    {"- a\nb: 1", ~c"Invalid sequence", 2, 1},
    {<<"a: ", 0xFF>>, ~c"Invalid Unicode character at byte #4", :undefined, :undefined},
    {<<"a: caf", 0xE9, "\n">>, ~c"Invalid Unicode character at byte #7", :undefined, :undefined}
  ]

  for {{document, expected}, index} <- Enum.with_index(@documents) do
    @tag document: document, expected: Macro.escape(expected)
    test "document #{index}: #{document |> inspect() |> String.slice(0, 60)}", ctx do
      {expected, _binding} = Code.eval_quoted(ctx.expected)
      assert YamlStringParser.parse(ctx.document) === {:ok, expected}
    end
  end

  test "errors name the place in the file" do
    for {document, text, line, column} <- @errors do
      assert {:error, {:malformed, {{:throw, {:yamerl_exception, [error]}}, ^document}}} =
               YamlStringParser.parse(document)

      assert {:yamerl_parsing_error, :error, ^text, ^line, ^column, name, _token, _} = error
      assert is_atom(name)
    end
  end

  test "characters that aren't allowed are errors" do
    for document <- ["a: \x01", "a: \"\x07\"", "~: a"] do
      assert {:error, {:malformed, {%{__exception__: true}, ^document}}} =
               YamlStringParser.parse(document)
    end
  end
end
