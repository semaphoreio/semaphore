defmodule Guard.Store.OIDCSessionTest do
  use ExUnit.Case, async: true

  alias Guard.Repo.OIDCSession
  alias Guard.Store.OIDCSession, as: Store

  defp session(attrs) do
    struct(
      %OIDCSession{
        refresh_token_enc: "refresh-token-enc",
        expires_at: DateTime.utc_now() |> DateTime.add(3600, :second)
      },
      attrs
    )
  end

  describe "valid_for_auth?/1" do
    test "accepts an unexpired session that still holds its refresh token" do
      assert Store.valid_for_auth?(session([]))
    end

    test "rejects a revoked session (refresh token nulled) that has not expired" do
      refute Store.valid_for_auth?(session(refresh_token_enc: nil))
    end

    test "rejects an expired session even when it still holds its refresh token" do
      expired = session(expires_at: DateTime.utc_now() |> DateTime.add(-60, :second))

      refute Store.valid_for_auth?(expired)
    end

    test "rejects a session that is both expired and revoked" do
      expired = session(refresh_token_enc: nil, expires_at: DateTime.add(DateTime.utc_now(), -60))

      refute Store.valid_for_auth?(expired)
    end
  end
end
