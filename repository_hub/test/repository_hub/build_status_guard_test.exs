defmodule RepositoryHub.BuildStatusGuardTest do
  use RepositoryHub.Case, async: false

  import ExUnit.CaptureLog
  import Mock

  alias RepositoryHub.{BuildStatusGuard, InternalApiFactory, Repo}

  setup do
    BuildStatusGuard.forget_missing_digest_column()

    %{
      request:
        InternalApiFactory.create_build_status_request(
          repository_id: Ecto.UUID.generate(),
          context: "ci/semaphoreci/push: Pipeline",
          source_id: Ecto.UUID.generate(),
          status: :PENDING
        )
    }
  end

  describe "claim/1" do
    test "claims a fresh check", %{request: request} do
      assert {:ok, %DateTime{}} = BuildStatusGuard.claim(request)
    end

    test "reports busy while another claim is live", %{request: request} do
      assert {:ok, _fence} = BuildStatusGuard.claim(request)
      assert :busy = BuildStatusGuard.claim(request)
    end

    test "takes over an expired lease", %{request: request} do
      assert {:ok, _fence} = BuildStatusGuard.claim(request)
      backdate_claim(request, BuildStatusGuard.lease_seconds() + 1)

      assert {:ok, _new_fence} = BuildStatusGuard.claim(request)
    end

    test "skips a pending after a terminal state was delivered", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert :skip = BuildStatusGuard.claim(%{request | status: :PENDING})
    end

    test "allows a terminal state after pending was delivered", %{request: request} do
      assert {:ok, fence} = BuildStatusGuard.claim(request)
      assert :ok = BuildStatusGuard.finalize(request, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(%{request | status: :SUCCESS})
    end

    test "skips a pending after a stopped state was delivered", %{request: request} do
      stopped = %{request | status: :STOPPED}
      assert {:ok, fence} = BuildStatusGuard.claim(stopped)
      assert :ok = BuildStatusGuard.finalize(stopped, fence)

      assert :skip = BuildStatusGuard.claim(%{request | status: :PENDING})
    end

    test "allows a terminal state after a terminal state", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(%{request | status: :FAILURE})
    end

    test "reports a terminal state that was already delivered as a duplicate", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert :duplicate = BuildStatusGuard.claim(success)
      assert [[nil]] = select_field(success, "claimed_at")
    end

    test "allows the same terminal state with another description", %{request: request} do
      success = %{request | status: :SUCCESS, description: "The build passed on Semaphore 2.0."}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      with_summary = %{success | description: "42 tests passed."}
      assert {:ok, summary_fence} = BuildStatusGuard.claim(with_summary)
      assert :ok = BuildStatusGuard.finalize(with_summary, summary_fence)

      assert :duplicate = BuildStatusGuard.claim(with_summary)
      assert {:ok, _fence} = BuildStatusGuard.claim(success)
    end

    test "allows the same terminal state and description with another url", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(%{success | url: success.url <> "/other"})
    end

    test "claims a status the enum does not know, leaving it to request validation", %{request: request} do
      assert {:ok, _fence} = BuildStatusGuard.claim(%{request | status: 99})
    end

    test "a later claim forgets the delivered status until it is finalized", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      failure = %{request | status: :FAILURE}
      assert {:ok, failure_fence} = BuildStatusGuard.claim(failure)
      assert [["SUCCESS", nil]] = select_fields(success, "last_state, last_digest")
      assert :ok = BuildStatusGuard.release(failure, failure_fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(success)
    end

    test "allows a repeated pending", %{request: request} do
      assert {:ok, fence} = BuildStatusGuard.claim(request)
      assert :ok = BuildStatusGuard.finalize(request, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(request)
    end

    test "allows a repeated terminal state whose delivery was released", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.release(success, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(success)
    end

    test "allows a terminal state that suppression only recorded", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert :suppressed = BuildStatusGuard.claim(%{success | suppress: true})

      assert {:ok, _fence} = BuildStatusGuard.claim(success)
    end

    test "a suppressed repeat of a delivered terminal state keeps it a duplicate", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert :suppressed = BuildStatusGuard.claim(%{success | suppress: true})
      assert :duplicate = BuildStatusGuard.claim(success)
    end

    test "a suppressed terminal in another state forgets the delivered status", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      failure = %{request | status: :FAILURE}
      assert :suppressed = BuildStatusGuard.claim(%{failure | suppress: true})
      assert [["FAILURE", nil]] = select_fields(failure, "last_state, last_digest")

      assert {:ok, _fence} = BuildStatusGuard.claim(failure)
    end

    test "suppresses a pending when the caller asked for suppression", %{request: request} do
      assert :suppressed = BuildStatusGuard.claim(%{request | suppress: true})
    end

    test "suppresses a terminal state when nothing is outstanding", %{request: request} do
      assert :suppressed = BuildStatusGuard.claim(%{request | status: :SUCCESS, suppress: true})
    end

    test "a suppressed terminal still records its state, so a later pending is stale",
         %{request: request} do
      assert :suppressed = BuildStatusGuard.claim(%{request | status: :SUCCESS, suppress: true})

      # without the record, this pending would be delivered with nothing left
      # to terminate it - the stranded check this feature must never cause
      assert :skip = BuildStatusGuard.claim(%{request | status: :PENDING})
    end

    test "a suppressed pending records nothing, so a later suppressed terminal stays suppressed",
         %{request: request} do
      assert :suppressed = BuildStatusGuard.claim(%{request | suppress: true})

      assert :suppressed = BuildStatusGuard.claim(%{request | status: :SUCCESS, suppress: true})
    end

    test "a suppressed terminal reports busy while a pending delivery is in flight",
         %{request: request} do
      # claimed but not finalized: last_state is still nil even though a
      # PENDING is on its way to the provider
      assert {:ok, _fence} = BuildStatusGuard.claim(request)

      assert :busy = BuildStatusGuard.claim(%{request | status: :SUCCESS, suppress: true})
    end

    test "a suppressed terminal takes over an expired claim instead of recording under it",
         %{request: request} do
      # a PENDING that reached the provider and then stalled before finalize:
      # the claim is expired, but claimed_at is still set and its fence still
      # matches, so recording under it would be undone by the old claimant
      assert {:ok, stale_fence} = BuildStatusGuard.claim(request)
      backdate_claim(request, BuildStatusGuard.lease_seconds() + 1)

      success = %{request | status: :SUCCESS, suppress: true}

      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      # the stalled claimant wakes up: its fence must no longer be valid
      assert :ok = BuildStatusGuard.finalize(request, stale_fence)

      assert [["SUCCESS"]] = select_field(request, "last_state")
    end

    test "a suppressed terminal reconciles once the in-flight pending is recorded",
         %{request: request} do
      assert {:ok, fence} = BuildStatusGuard.claim(request)
      assert :busy = BuildStatusGuard.claim(%{request | status: :SUCCESS, suppress: true})
      assert :ok = BuildStatusGuard.finalize(request, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(%{request | status: :SUCCESS, suppress: true})
    end

    test "delivers a suppressed terminal state that reconciles an outstanding pending",
         %{request: request} do
      assert {:ok, fence} = BuildStatusGuard.claim(request)
      assert :ok = BuildStatusGuard.finalize(request, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(%{request | status: :SUCCESS, suppress: true})
    end

    test "suppresses a terminal state once the pending has been reconciled",
         %{request: request} do
      assert {:ok, pending_fence} = BuildStatusGuard.claim(request)
      assert :ok = BuildStatusGuard.finalize(request, pending_fence)

      success = %{request | status: :SUCCESS, suppress: true}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert :suppressed = BuildStatusGuard.claim(success)
    end

    test "claims a check whose context exceeds 255 characters", %{request: request} do
      request = %{request | context: "ci/semaphoreci/push: " <> String.duplicate("b", 300)}

      assert {:ok, %DateTime{}} = BuildStatusGuard.claim(request)
    end

    test "returns invalid_key for a malformed repository_id", %{request: request} do
      request = %{request | repository_id: "not-a-uuid"}

      assert {:error, :invalid_key} = BuildStatusGuard.claim(request)
    end

    test "reports guard_unavailable while the table is missing", %{request: request} do
      Repo.query!("ALTER TABLE build_status_guards RENAME TO build_status_guards_hidden")

      try do
        assert {:error, :guard_unavailable} = BuildStatusGuard.claim(request)
      after
        Repo.query!("ALTER TABLE build_status_guards_hidden RENAME TO build_status_guards")
      end
    end

    test "claims, finalizes and releases before the has_check_run migration", %{request: request} do
      Repo.query!("ALTER TABLE build_status_guards RENAME COLUMN has_check_run TO has_check_run_hidden")

      try do
        success = %{request | status: :SUCCESS}
        assert {:ok, fence} = BuildStatusGuard.claim(success)
        assert :ok = BuildStatusGuard.finalize(success, fence)
        assert :skip = BuildStatusGuard.claim(request)

        rerun = %{success | source_id: Ecto.UUID.generate()}
        assert {:ok, rerun_fence} = BuildStatusGuard.claim(rerun)
        assert :ok = BuildStatusGuard.release(rerun, rerun_fence)
      after
        Repo.query!("ALTER TABLE build_status_guards RENAME COLUMN has_check_run_hidden TO has_check_run")
      end
    end

    test "claims, finalizes and suppresses before the last_digest migration", %{request: request} do
      hide_digest_column()

      try do
        success = %{request | status: :SUCCESS}

        log =
          capture_log(fn ->
            assert {:ok, fence} = BuildStatusGuard.claim(success)
            assert :ok = BuildStatusGuard.finalize(success, fence)
          end)

        assert log =~ "last_digest column is missing"
        assert [["SUCCESS", nil]] = select_fields(success, "last_state, claimed_at")

        assert :skip = BuildStatusGuard.claim(request)
        assert :suppressed = BuildStatusGuard.claim(%{request | status: :FAILURE, suppress: true})

        assert {:ok, repeat_fence} = BuildStatusGuard.claim(success)
        assert :ok = BuildStatusGuard.release(success, repeat_fence)
      after
        show_digest_column()
      end
    end

    test "probes for the missing last_digest column once per interval", %{request: request} do
      hide_digest_column()

      try do
        with_mock Watchman, [:passthrough], [] do
          capture_log(fn ->
            assert {:ok, fence} = BuildStatusGuard.claim(request)
            assert :ok = BuildStatusGuard.finalize(request, fence)
            assert {:ok, _fence} = BuildStatusGuard.claim(%{request | status: :SUCCESS})
          end)

          assert_called_exactly(Watchman.increment("build_status_guard.digest_column_missing"), 1)
        end
      after
        Repo.query!("ALTER TABLE build_status_guards RENAME COLUMN last_digest_hidden TO last_digest")
      end

      success = %{request | status: :SUCCESS, source_id: Ecto.UUID.generate()}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)
      assert [[nil]] = select_field(success, "last_digest")

      BuildStatusGuard.forget_missing_digest_column()
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)
      assert :duplicate = BuildStatusGuard.claim(success)
    end

    test "guards checks independently per source_id", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      rerun = %{request | status: :PENDING, source_id: Ecto.UUID.generate()}
      assert {:ok, _fence} = BuildStatusGuard.claim(rerun)
    end
  end

  describe "release/2" do
    test "no-ops on a malformed repository_id", %{request: request} do
      request = %{request | repository_id: "not-a-uuid"}

      assert :ok = BuildStatusGuard.release(request, DateTime.utc_now())
    end

    test "clears the lease without recording a delivery", %{request: request} do
      assert {:ok, fence} = BuildStatusGuard.claim(request)
      assert :ok = BuildStatusGuard.release(request, fence)

      assert {:ok, _fence} = BuildStatusGuard.claim(request)
      assert [[nil]] = select_field(request, "last_state")
    end
  end

  describe "finalize/2" do
    test "no-ops on a malformed repository_id", %{request: request} do
      request = %{request | repository_id: "not-a-uuid"}

      assert :ok = BuildStatusGuard.finalize(request, DateTime.utc_now())
    end

    test "records the delivered state and clears the lease", %{request: request} do
      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert [["SUCCESS", nil, digest]] = select_fields(success, "last_state, claimed_at, last_digest")
      assert digest =~ ~r/\A[0-9a-f]{64}\z/
    end

    test "a stale fence does not overwrite newer state", %{request: request} do
      assert {:ok, stale_fence} = BuildStatusGuard.claim(request)
      backdate_claim(request, BuildStatusGuard.lease_seconds() + 1)

      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      assert :ok = BuildStatusGuard.finalize(%{request | status: :PENDING}, stale_fence)

      assert [["SUCCESS"]] = select_field(request, "last_state")
    end

    test "a stale fence is counted and names the check it could not record", %{request: request} do
      assert {:ok, stale_fence} = BuildStatusGuard.claim(request)
      backdate_claim(request, BuildStatusGuard.lease_seconds() + 1)

      success = %{request | status: :SUCCESS}
      assert {:ok, fence} = BuildStatusGuard.claim(success)
      assert :ok = BuildStatusGuard.finalize(success, fence)

      with_mock Watchman, [:passthrough], [] do
        log =
          capture_log(fn ->
            assert :ok = BuildStatusGuard.finalize(request, stale_fence)
          end)

        assert_called(Watchman.increment("build_status_guard.stale_fence"))

        assert log =~ request.repository_id
        assert log =~ request.commit_sha
        assert log =~ request.context
        assert log =~ request.source_id
      end
    end
  end

  describe "mark_check_run/1 and check_run_on_commit?/1" do
    test "a commit without a mark has no check-run", %{request: request} do
      assert {:ok, false} = BuildStatusGuard.check_run_on_commit?(request)
    end

    test "a mark on the claimed row is seen by every pipeline of the commit", %{request: request} do
      assert {:ok, _fence} = BuildStatusGuard.claim(request)
      assert :ok = BuildStatusGuard.mark_check_run(request)

      assert [[true, nil]] = select_fields(request, "has_check_run, last_state")
      assert {:ok, true} = BuildStatusGuard.check_run_on_commit?(%{request | source_id: Ecto.UUID.generate()})
    end

    test "creates the row for a request that wasn't claimed", %{request: request} do
      unguarded = %{request | source_id: ""}

      assert :ok = BuildStatusGuard.mark_check_run(unguarded)
      assert :ok = BuildStatusGuard.mark_check_run(unguarded)

      assert [[true]] = select_field(unguarded, "has_check_run")
      assert {:ok, true} = BuildStatusGuard.check_run_on_commit?(request)
    end

    test "a mark is scoped to its commit and context", %{request: request} do
      assert :ok = BuildStatusGuard.mark_check_run(request)

      assert {:ok, false} = BuildStatusGuard.check_run_on_commit?(%{request | context: "ci/semaphoreci/pr: Pipeline"})
      assert {:ok, false} = BuildStatusGuard.check_run_on_commit?(%{request | commit_sha: "other"})

      assert {:ok, false} =
               BuildStatusGuard.check_run_on_commit?(%{request | repository_id: Ecto.UUID.generate()})
    end

    test "a claim keeps the mark", %{request: request} do
      assert :ok = BuildStatusGuard.mark_check_run(request)
      assert {:ok, fence} = BuildStatusGuard.claim(request)
      assert :ok = BuildStatusGuard.finalize(request, fence)

      assert [[true]] = select_field(request, "has_check_run")
    end

    test "an invalid repository_id is reported, not raised", %{request: request} do
      invalid = %{request | repository_id: "not-a-uuid"}

      assert {:error, :invalid_key} = BuildStatusGuard.mark_check_run(invalid)
      assert {:error, :invalid_key} = BuildStatusGuard.check_run_on_commit?(invalid)
    end
  end

  defp hide_digest_column,
    do: Repo.query!("ALTER TABLE build_status_guards RENAME COLUMN last_digest TO last_digest_hidden")

  defp show_digest_column do
    Repo.query!("ALTER TABLE build_status_guards RENAME COLUMN last_digest_hidden TO last_digest")
    BuildStatusGuard.forget_missing_digest_column()
  end

  defp backdate_claim(request, seconds) do
    Repo.query!(
      "UPDATE build_status_guards SET claimed_at = now() - make_interval(secs => $5) " <>
        "WHERE repository_id = $1 AND commit_sha = $2 AND context = $3 AND source_id = $4",
      key_params(request) ++ [seconds]
    )
  end

  defp select_field(request, field), do: select_fields(request, field)

  defp select_fields(request, fields) do
    Repo.query!(
      "SELECT #{fields} FROM build_status_guards " <>
        "WHERE repository_id = $1 AND commit_sha = $2 AND context = $3 AND source_id = $4",
      key_params(request)
    ).rows
  end

  defp key_params(request) do
    [
      Ecto.UUID.dump!(request.repository_id),
      request.commit_sha,
      request.context,
      request.source_id
    ]
  end
end
