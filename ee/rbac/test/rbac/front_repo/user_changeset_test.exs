defmodule Rbac.FrontRepo.UserChangesetTest do
  @moduledoc """
  Which emails and names are stored, and in which form. Users come from the sign-in of other
  systems, so a stricter rule would keep people out.
  """

  use ExUnit.Case, async: true

  alias Rbac.FrontRepo.User

  @emails [
    {"a@b.co", true},
    {"A.b+c-d_e%f@x-y.z.ORG", true},
    {"a@b_c.co", true},
    {"a@b.c_d", true},
    {"a@-b.co", true},
    {"a@1.2.3.44", true},
    {"a@b.co\n", true},
    {"forêt@example.com", true},
    {"ú@example.com", true},
    {"a@forêt.fr", true},
    {"jörg@example.com", false},
    {"josé@example.com", false},
    {"a@münchen.de", false},
    {"иван@example.com", false},
    {"日本@example.com", false},
    {"a@b", false},
    {"a@b.c", false},
    {"@b.co", false},
    {"a@.co", false},
    {"a@b..co", false},
    {"a@b@c.co", false},
    {"a b@c.co", false},
    {" a@b.co", false},
    {"a@b.co ", false},
    {"a@b.co\n\n", false},
    {"a@b.co\r\n", false},
    {"a\n@b.co", false},
    {"a'b@c.co", false},
    {"\"a\"@b.co", false},
    {"", false}
  ]

  test "emails" do
    for {email, valid?} <- @emails do
      assert {email, valid?(email)} == {email, valid?}
    end
  end

  test "long emails" do
    assert valid?(String.duplicate("a.", 3_000) <> "@example.com")
    assert valid?("a@b.co" <> String.duplicate("m", 5_000))
    refute valid?(String.duplicate("a", 20_000))
  end

  # The pattern reads bytes. A letter outside of ASCII passes when each of its bytes does.
  test "every byte, and every letter of two bytes" do
    letters = Enum.concat([[0xAA, 0xB5, 0xBA], 0xC0..0xD6, 0xD8..0xF6, 0xF8..0xFF])
    word = Enum.concat([?0..?9, ?A..?Z, [?_], ?a..?z, letters])

    accepted = fn before, rest ->
      Enum.filter(0..255, &valid?(before <> <<&1>> <> rest))
    end

    assert accepted.("a", "b@example.com") == Enum.sort(~c"%+-." ++ word)
    assert accepted.("a@ex", "ample.com") == Enum.sort(~c"-." ++ word)
    assert accepted.("a@example.co", "m") == word
    assert accepted.("a@example.com", "") == [?\n | word]

    two_bytes = Enum.count(0x80..0x7FF, &valid?("a" <> <<&1::utf8>> <> "@example.com"))
    assert two_bytes == 87
  end

  test "blank text is stored as nothing, and spaces around a text are kept" do
    for {given, stored} <- [{"", nil}, {"  ", nil}, {" a ", " a "}, {"\t", nil}] do
      changeset = User.changeset(%User{company: "x"}, %{company: given})
      assert {given, changeset.changes} == {given, %{company: stored}}
    end

    assert %{errors: [name: _]} = User.changeset(%User{email: "a@b.co"}, %{name: "  "})
  end

  defp valid?(email), do: User.changeset(%User{}, %{email: email, name: "n"}).valid?
end
