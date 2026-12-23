defmodule Dashboardhub.PageToken.Test do
  @moduledoc """
  Callers keep page tokens and send them back later, to whichever version of the service answers.
  """

  use ExUnit.Case

  import Dashboardhub.Messages
  import Dashboardhub.Wire

  alias Dashboardhub.Repo
  alias Dashboardhub.Store

  @apis [:public, :internal]

  # Two rows have the same time, so the id decides between them.
  @rows [
    {"00000000-0000-4000-8000-000000000003", "first", ~N[2024-02-29 23:59:58]},
    {"00000000-0000-4000-8000-000000000001", "second", ~N[2024-02-29 23:59:59]},
    {"00000000-0000-4000-8000-000000000002", "third", ~N[2024-02-29 23:59:59]},
    {"00000000-0000-4000-8000-000000000000", "fourth", ~N[2024-03-01 00:00:00]}
  ]

  # Given out after "second" by the service on Erlang 25.
  @old_token "g3QAAAACZAACaWRtAAAAJDAwMDAwMDAwLTAwMDAtNDAwMC04MDAwLTAwMDAwMDAwMDAwMWQAC2lu" <>
               "c2VydGVkX2F0dAAAAAlkAApfX3N0cnVjdF9fZAAURWxpeGlyLk5haXZlRGF0ZVRpbWVkAAhjYWxl" <>
               "bmRhcmQAE0VsaXhpci5DYWxlbmRhci5JU09kAANkYXlhHWQABGhvdXJhF2QAC21pY3Jvc2Vjb25k" <>
               "aAJhAGEAZAAGbWludXRlYTtkAAVtb250aGECZAAGc2Vjb25kYTtkAAR5ZWFyYgAAB-g="

  setup do
    Store.clear!()
    for {id, name, time} <- @rows, do: insert(org(), id, name, time)
    :ok
  end

  for api <- @apis do
    describe "#{api} API" do
      @api api

      test "walks through all pages in the order of creation" do
        assert {["first", "second"], token} = page(@api, 2, "")
        assert {["third", "fourth"], ""} = page(@api, 2, token)

        assert {["first"], token} = page(@api, 1, "")
        assert {["second"], token} = page(@api, 1, token)
        assert {["third"], token} = page(@api, 1, token)
        assert {["fourth"], ""} = page(@api, 1, token)

        # The size of the page can change on the way.
        assert {["fourth"], ""} = page(@api, 100, token)
      end

      test "a token holds the time and the id of the last dashboard" do
        {_names, token} = page(@api, 2, "")

        assert token |> Base.url_decode64!() |> :erlang.binary_to_term() ==
                 %{
                   id: "00000000-0000-4000-8000-000000000001",
                   inserted_at: ~N[2024-02-29 23:59:59]
                 }
      end

      test "a token of any version of Erlang works" do
        assert {["third", "fourth"], ""} = page(@api, 2, @old_token)

        values = @old_token |> Base.url_decode64!() |> :erlang.binary_to_term()

        # Erlang 26 writes atoms in another way than the versions before it.
        for version <- [1, 2] do
          assert {["third", "fourth"], ""} = page(@api, 2, token(values, minor_version: version))
        end
      end

      test "a token of a dashboard that is gone, or of another organization" do
        Store.clear!()
        {id, _name, time} = Enum.at(@rows, 2)
        insert(org(), id, "third", time)
        insert("12345678-1234-5678-0000-020202020202", hd(@rows) |> elem(0), "other", time)

        assert {["third"], ""} = page(@api, 2, @old_token)
      end

      test "other ways to write the same time" do
        values = @old_token |> Base.url_decode64!() |> :erlang.binary_to_term()

        for time <- [
              ~N[2024-02-29 23:59:59.000001],
              ~N[2024-02-29 23:59:59.999999],
              ~U[2024-02-29 23:59:59Z],
              "2024-02-29T23:59:59"
            ] do
          assert {["third", "fourth"], ""} = page(@api, 2, token(%{values | inserted_at: time}))
        end

        # The form without names of the fields.
        assert {["third", "fourth"], ""} = page(@api, 2, token([values.inserted_at, values.id]))
      end

      test "a token that can't be read" do
        values = @old_token |> Base.url_decode64!() |> :erlang.binary_to_term()

        for token <- [
              "abc",
              "!",
              " ",
              "AAAA",
              String.slice(@old_token, 0..-5//1),
              @old_token <> "AAAA",
              String.replace(@old_token, "_", "/") <> "=",
              token(%{}),
              token("text"),
              token(1),
              token(nil),
              token(%{id: values.id}),
              token(Map.put(values, :name, "x")),
              token(%{values | id: "nope"}),
              token(%{values | id: nil}),
              token(%{values | inserted_at: "nope"}),
              token(%{values | inserted_at: 1}),
              token(%{values | inserted_at: &String.length/1}),
              Base.url_encode64(<<131, 119, 13, "never_seen_at">>)
            ] do
          assert %{status: "2", body: nil} = answer = request(@api, :list, [2, token]),
                 inspect(token)

          assert answer.message == "Internal Server Error"
        end
      end
    end
  end

  defp page(api, size, token) do
    %{status: "0", body: body} = request(api, :list, [size, token])
    fields = fields(body)

    names =
      for {1, dashboard} <- fields do
        {1, metadata} = List.keyfind(fields(dashboard), 1, 0)
        {1, name} = List.keyfind(fields(metadata), 1, 0)
        name
      end

    {names, for({2, token} <- fields, into: "", do: token)}
  end

  defp token(term, options \\ []),
    do: term |> :erlang.term_to_binary(options) |> Base.url_encode64()

  defp insert(org, id, name, time) do
    content = %{"metadata" => %{"name" => name}, "spec" => %{"widgets" => []}}

    Repo.insert!(%Repo.Dashboard{
      id: id,
      org_id: org,
      name: name,
      content: content,
      inserted_at: time,
      updated_at: time
    })
  end
end
