defmodule Scheduler.PageTokensTest do
  @moduledoc """
  Two versions of the service run side by side during a deploy, so each one gets page tokens that
  the other one made.
  """

  use ExUnit.Case

  alias InternalApi.PeriodicScheduler.{ListKeysetRequest, ListKeysetResponse}
  alias Scheduler.Periodics.Model.Periodics
  alias Scheduler.PeriodicsRepo

  @org "11111111-1111-4111-8111-111111111111"

  # Made on Erlang 24 for the second of the four tasks
  @old_tokens %{
    BY_NAME_ASC:
      "g3QAAAACZAACaWRtAAAAJDQ0NDQ0NDQ0LTQ0NDQtNDQ0NC04NDQ0LTQ0NDQ0NDQ0NDQ0MmQABG5hbWVtAAAA" <>
        "CUdyw7bDn2UgMg==",
    BY_CREATION_DATE_DESC:
      "g3QAAAACZAACaWRtAAAAJDQ0NDQ0NDQ0LTQ0NDQtNDQ0NC04NDQ0LTQ0NDQ0NDQ0NDQ0MmQAC2luc2VydGVk" <>
        "X2F0dAAAAAlkAApfX3N0cnVjdF9fZAAURWxpeGlyLk5haXZlRGF0ZVRpbWVkAAhjYWxlbmRhcmQAE0VsaXhp" <>
        "ci5DYWxlbmRhci5JU09kAANkYXlhDmQABGhvdXJhFmQAC21pY3Jvc2Vjb25kaAJiAAHiQGEGZAAGbWludXRl" <>
        "YQ1kAAVtb250aGELZAAGc2Vjb25kYRZkAAR5ZWFyYgAAB-c="
  }

  setup do
    Test.Helpers.truncate_db()

    for n <- 1..4 do
      PeriodicsRepo.insert!(%Periodics{
        id: "44444444-4444-4444-8444-44444444444#{n}",
        requester_id: @org,
        organization_id: @org,
        name: "Größe #{n}",
        project_name: "Project 1",
        project_id: @org,
        recurring: false,
        inserted_at: NaiveDateTime.add(~N[2023-11-14 22:13:24.123456], -n, :second)
      })
    end

    :ok
  end

  for order <- [:BY_NAME_ASC, :BY_CREATION_DATE_DESC] do
    test "#{order}: from page to page and back" do
      first = list(unquote(order), "", :NEXT)
      assert {["Größe 1", "Größe 2"], "", next} = first

      assert {["Größe 3", "Größe 4"], previous, ""} = list(unquote(order), next, :NEXT)
      assert list(unquote(order), previous, :PREV) == first
    end

    test "#{order}: a token of the old version" do
      token = @old_tokens[unquote(order)]

      assert {["Größe 3", "Größe 4"], _previous, ""} = list(unquote(order), token, :NEXT)
      assert {["Größe 1"], "", _next} = list(unquote(order), token, :PREV)
    end

    test "#{order}: a new token has the content of the old one" do
      {_names, "", token} = list(unquote(order), "", :NEXT)

      assert content(token) == content(@old_tokens[unquote(order)])
    end
  end

  test "a token that isn't one is refused" do
    for token <- ["x", "????", Base.url_encode64("text")] do
      assert catch_error(list(:BY_NAME_ASC, token, :NEXT))
    end
  end

  test "a token with an unknown atom or a function is refused" do
    for term <- [<<131, 119, 12, "never_seen_1">>, :erlang.term_to_binary(%{name: &is_nil/1})] do
      assert catch_error(list(:BY_NAME_ASC, Base.url_encode64(term), :NEXT))
    end
  end

  defp list(order, token, direction) do
    %ListKeysetResponse{} =
      answer =
      Scheduler.Grpc.Server.list_keyset(
        %ListKeysetRequest{
          organization_id: @org,
          page_size: 2,
          order: order,
          page_token: token,
          direction: direction
        },
        nil
      )

    {Enum.map(answer.periodics, & &1.name), answer.prev_page_token, answer.next_page_token}
  end

  defp content(token), do: token |> Base.url_decode64!() |> :erlang.binary_to_term()
end
