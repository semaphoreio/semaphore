defmodule Zebra.Workers.FinishedJobCleanerTest do
  use Zebra.DataCase

  alias Zebra.LegacyRepo, as: Repo
  alias Zebra.Models.Job
  alias Zebra.Workers.FinishedJobCleaner, as: Cleaner

  @ssh_key "fake-debug-ssh-key"

  # Tests here leave a cursor behind, and a cursor makes Job.create_copy/2
  # trim old originals. Do not leak it to modules that skip DataCase's setup.
  setup do
    on_exit(fn ->
      Ecto.Adapters.SQL.query!(Zebra.LegacyRepo, "truncate table job_cleanup_cursors;")
    end)

    :ok
  end

  defp worker(overrides \\ []) do
    {:ok, worker} =
      Cleaner.build(
        Keyword.merge(
          # most tests walk from the oldest job; the default is covered in
          # "first start"
          [cutoff_days: 3, batch_size: 100, naptime: 1, longnaptime: 2, first_start: :beginning],
          overrides
        )
      )

    worker
  end

  # the :request mode, FinishedJobRequestTrimmer, with the cleaner's 3 days
  # cutoff unless overridden
  defp trimmer(overrides \\ []), do: worker(Keyword.merge([mode: :request], overrides))

  defp days_ago(days, extra_seconds \\ 0) do
    DateTime.utc_now()
    |> DateTime.add(-days * 86_400 - extra_seconds, :second)
    |> DateTime.truncate(:second)
  end

  defp finished_job(finished_at, params \\ %{}) do
    {:ok, job} =
      Support.Factories.Job.create(
        :finished,
        Map.merge(
          %{result: "passed", finished_at: finished_at, private_ssh_key: @ssh_key},
          params
        )
      )

    job
  end

  defp run_to_completion(worker, acc \\ %{scanned: 0, cleaned: 0, trimmed: 0, ticks: 0}) do
    {:ok, stats} = Cleaner.tick(worker)

    acc = %{
      scanned: acc.scanned + stats.scanned,
      cleaned: acc.cleaned + Map.get(stats, :cleaned, 0),
      trimmed: acc.trimmed + Map.get(stats, :trimmed, 0),
      ticks: acc.ticks + 1
    }

    if stats.scanned == 0, do: acc, else: run_to_completion(worker, acc)
  end

  describe ".tick" do
    test "clears credentials of jobs finished before the cutoff" do
      old = finished_job(days_ago(3, 60))
      older = finished_job(days_ago(200))

      assert {:ok, %{scanned: 2, cleaned: 2}} = Cleaner.tick(worker())

      for job <- [old, older] do
        reloaded = Job.reload(job)
        assert is_nil(reloaded.agent_auth_token)
        assert is_nil(reloaded.private_ssh_key)
        assert reloaded.aasm_state == "finished"
        assert reloaded.result == "passed"
      end
    end

    test "leaves jobs finished after the cutoff untouched" do
      recent = finished_job(days_ago(2))
      just_inside = finished_job(days_ago(3, -3600))

      assert {:ok, %{scanned: 0, cleaned: 0}} = Cleaner.tick(worker())

      for job <- [recent, just_inside] do
        reloaded = Job.reload(job)
        # post-job processing may still need the token
        assert reloaded.agent_auth_token == "lol"
        assert reloaded.private_ssh_key == @ssh_key
      end
    end

    test "never touches jobs that are not finished" do
      {:ok, running} = Support.Factories.Job.create(:started, %{private_ssh_key: @ssh_key})

      # a finished_at in the past on a job that is not finished must not matter either
      {:ok, odd} =
        Support.Factories.Job.create(:started, %{
          private_ssh_key: @ssh_key,
          finished_at: days_ago(10)
        })

      run_to_completion(worker())

      for job <- [running, odd] do
        reloaded = Job.reload(job)
        assert reloaded.agent_auth_token == "lol"
        assert reloaded.private_ssh_key == @ssh_key
      end
    end

    test "respects the batch size and resumes from its cursor" do
      jobs = for d <- 10..14, do: finished_job(days_ago(d))

      w = worker(batch_size: 2)

      assert {:ok, %{scanned: 2, cleaned: 2}} = Cleaner.tick(w)
      assert Enum.count(jobs, fn j -> is_nil(Job.reload(j).agent_auth_token) end) == 2

      # a fresh worker with the same config (a restart) continues where it stopped
      assert {:ok, %{scanned: 2, cleaned: 2}} = Cleaner.tick(worker(batch_size: 2))
      assert {:ok, %{scanned: 1, cleaned: 1}} = Cleaner.tick(w)
      assert {:ok, %{scanned: 0, cleaned: 0}} = Cleaner.tick(w)

      assert Enum.all?(jobs, fn j -> is_nil(Job.reload(j).agent_auth_token) end)
    end

    test "walks jobs that share a finished_at one by one" do
      finished_at = days_ago(20)
      jobs = for _ <- 1..3, do: finished_job(finished_at)

      assert %{scanned: 3, cleaned: 3, ticks: 4} = run_to_completion(worker(batch_size: 1))
      assert Enum.all?(jobs, fn j -> is_nil(Job.reload(j).private_ssh_key) end)
    end

    test "jobs crossing the cutoff later are picked up by the same cursor" do
      finished_job(days_ago(30))
      w = worker()

      assert %{cleaned: 1} = run_to_completion(w)

      later = finished_job(days_ago(2))
      assert %{cleaned: 0} = run_to_completion(w)
      assert Job.reload(later).agent_auth_token == "lol"

      # two days later the job is past the cutoff
      assert %{cleaned: 1} = run_to_completion(worker(cutoff_days: 1))
      assert is_nil(Job.reload(later).agent_auth_token)
    end

    test "a second full pass changes nothing" do
      for d <- 5..8, do: finished_job(days_ago(d))
      finished_job(days_ago(9), %{agent_auth_token: nil, private_ssh_key: nil})

      assert %{scanned: 5, cleaned: 4} = run_to_completion(worker())

      Repo.delete_all("job_cleanup_cursors")

      assert %{scanned: 5, cleaned: 0} = run_to_completion(worker())
    end

    test "separate cursors make separate passes" do
      finished_job(days_ago(5))

      assert %{scanned: 1} = run_to_completion(worker(cursor_name: "a"))
      assert %{scanned: 0} = run_to_completion(worker(cursor_name: "a"))
      assert %{scanned: 1, cleaned: 0} = run_to_completion(worker(cursor_name: "b"))
    end
  end

  describe "first start" do
    defp default_worker(overrides \\ []) do
      {:ok, worker} =
        Cleaner.build(
          Keyword.merge([cutoff_days: 3, batch_size: 100, naptime: 1, longnaptime: 2], overrides)
        )

      worker
    end

    test "starts the cursor at the cutoff and leaves older jobs alone" do
      old = finished_job(days_ago(10))
      older = finished_job(days_ago(400))

      assert %{scanned: 0, cleaned: 0} = run_to_completion(default_worker())

      for job <- [old, older] do
        reloaded = Job.reload(job)
        assert reloaded.agent_auth_token == "lol"
        assert reloaded.private_ssh_key == @ssh_key
      end

      {cursor_finished_at, _} = cursor("finished_job_cleaner")

      assert_in_delta NaiveDateTime.diff(NaiveDateTime.utc_now(), cursor_finished_at),
                      3 * 86_400,
                      120
    end

    test "cleans jobs that pass the cutoff after the first start" do
      old = finished_job(days_ago(10))
      w = default_worker()
      # first tick: cursor at now - 3 days
      assert %{scanned: 0} = run_to_completion(w)

      new = finished_job(days_ago(2))
      assert %{cleaned: 0} = run_to_completion(w)
      assert Job.reload(new).agent_auth_token == "lol"

      # later the new job is past the cutoff (simulated with a shorter one)
      assert %{scanned: 1, cleaned: 1} = run_to_completion(default_worker(cutoff_days: 1))
      assert is_nil(Job.reload(new).agent_auth_token)
      assert is_nil(Job.reload(new).private_ssh_key)
      assert Job.reload(old).agent_auth_token == "lol"
    end

    test "the request trimmer also starts at the cutoff" do
      alias Zebra.Workers.JobRequestFactory.JobRequest

      request = %{
        "commands" => ["make test"],
        "env_vars" => [
          JobRequest.env_var("SEMAPHORE_GIT_SHA", "4f3b2a1"),
          JobRequest.env_var("MY_SECRET", "s3cr3t")
        ]
      }

      old = finished_job(days_ago(10), %{request: request})
      w = default_worker(mode: :request)
      assert %{scanned: 0, trimmed: 0} = run_to_completion(w)
      assert Job.reload(old).request == request

      new = finished_job(days_ago(2), %{request: request})
      assert %{trimmed: 1} = run_to_completion(default_worker(mode: :request, cutoff_days: 1))

      assert Job.reload(new).request == %{
               "env_vars" => [JobRequest.env_var("SEMAPHORE_GIT_SHA", "4f3b2a1")]
             }

      assert Job.reload(old).request == request
    end

    test "an existing cursor is kept, whatever first_start says" do
      old = finished_job(days_ago(10))
      assert %{scanned: 0} = run_to_completion(default_worker())

      assert %{scanned: 0} = run_to_completion(worker(first_start: :beginning))
      assert Job.reload(old).agent_auth_token == "lol"
    end
  end

  # Holds a row lock in another transaction until :release is sent.
  defp hold_lock(sql, params) do
    parent = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.query!(sql, params)
          send(parent, :held)

          receive do
            :release -> :ok
          after
            10_000 -> :timeout
          end
        end)
      end)

    assert_receive :held, 5_000
    holder
  end

  defp release(holder) do
    send(holder.pid, :release)
    Task.await(holder, 10_000)
  end

  defp cursor(name) do
    Repo.one(
      from(c in "job_cleanup_cursors",
        where: c.name == ^name,
        select: {c.finished_at, c.job_id}
      )
    )
  end

  describe ".tick with locks held elsewhere" do
    test "skips the tick without moving the cursor when another instance holds it" do
      w = worker()
      # creates the cursor row
      assert {:ok, %{scanned: 0}} = Cleaner.tick(w)

      job = finished_job(days_ago(10))
      before = cursor(w.cursor_name)

      holder =
        hold_lock("SELECT name FROM job_cleanup_cursors WHERE name = $1 FOR UPDATE", [
          w.cursor_name
        ])

      with_mock Watchman, [:passthrough], increment: fn _ -> :ok end do
        assert {:ok, :locked} = Cleaner.tick(w)
        assert_called_exactly(Watchman.increment("finished_job_cleaner.locked"), 1)
      end

      release(holder)

      assert cursor(w.cursor_name) == before
      assert Job.reload(job).agent_auth_token == "lol"
      assert Cleaner.naptime(w, {:ok, :locked}) == w.longnaptime

      # once the other instance lets go, the same worker does the work
      assert {:ok, %{scanned: 1, cleaned: 1}} = Cleaner.tick(w)
      assert is_nil(Job.reload(job).agent_auth_token)
    end

    test "does not wait on a locked job row and stops the cursor before it" do
      first = finished_job(days_ago(12))
      locked = finished_job(days_ago(11))
      last = finished_job(days_ago(10))
      w = worker()

      holder =
        hold_lock("SELECT id FROM jobs WHERE id = $1 FOR UPDATE", [Ecto.UUID.dump!(locked.id)])

      {elapsed_us, result} = :timer.tc(fn -> Cleaner.tick(w) end)

      assert {:ok, %{scanned: 1, cleaned: 1, lock_skipped: 2}} = result
      # did not wait for the lock to be released
      assert elapsed_us < 5_000_000
      assert Cleaner.naptime(w, result) == w.naptime

      assert is_nil(Job.reload(first).agent_auth_token)
      assert Job.reload(locked).agent_auth_token == "lol"
      assert Job.reload(last).agent_auth_token == "lol"

      # while the lock is held, the cursor stays put
      assert {:ok, %{scanned: 0, lock_skipped: 2}} = Cleaner.tick(w)

      release(holder)

      assert {:ok, %{scanned: 2, cleaned: 2, lock_skipped: 0}} = Cleaner.tick(w)
      assert is_nil(Job.reload(locked).agent_auth_token)
      assert is_nil(Job.reload(last).agent_auth_token)
    end
  end

  describe "metrics" do
    test "reports per-tick counts and how far the cursor is behind the cutoff" do
      finished_job(days_ago(13))
      finished_job(days_ago(10))
      w = worker(batch_size: 1)

      with_mock Watchman, [:passthrough],
        submit: fn _, _ -> :ok end,
        submit: fn _, _, _ -> :ok end do
        assert {:ok, %{scanned: 1, cleaned: 1, lock_skipped: 0, cursor_lag_seconds: lag}} =
                 Cleaner.tick(w)

        # the cursor sits on the 13 days old job, the cutoff is 3 days ago
        assert_in_delta lag, 10 * 86_400, 120

        assert_called(Watchman.submit("finished_job_cleaner.scanned", 1, :count))
        assert_called(Watchman.submit("finished_job_cleaner.cleaned", 1, :count))
        assert_called(Watchman.submit("finished_job_cleaner.lock_skipped", 0, :count))
        assert_called(Watchman.submit("finished_job_cleaner.cursor_lag_seconds", lag))

        assert {:ok, %{scanned: 1, cursor_lag_seconds: lag2}} = Cleaner.tick(w)
        assert_in_delta lag2, 7 * 86_400, 120

        # caught up with the cutoff
        assert {:ok, %{scanned: 0, cursor_lag_seconds: 0}} = Cleaner.tick(w)
        assert_called(Watchman.submit("finished_job_cleaner.cursor_lag_seconds", 0))
      end
    end
  end

  describe "failed ticks" do
    test "a tick that raises is counted in tick.failed, per mode" do
      w = worker()
      t = trimmer()

      with_mock Watchman, [:passthrough], increment: fn _ -> :ok end do
        # a missing cursors table makes the tick's first query raise
        for worker <- [w, t] do
          assert {:error, :done} =
                   Repo.transaction(fn ->
                     Repo.query!("DROP TABLE job_cleanup_cursors")

                     assert {:error, %Postgrex.Error{}} = Cleaner.tick(worker)

                     Repo.rollback(:done)
                   end)
        end

        assert_called_exactly(Watchman.increment("finished_job_cleaner.tick.failed"), 1)
        assert_called_exactly(Watchman.increment("finished_job_request_trimmer.tick.failed"), 1)
      end

      assert Cleaner.naptime(w, {:error, :boom}) == w.longnaptime
    end

    test "a transaction that returns an error is counted in tick.failed" do
      with_mock Zebra.LegacyRepo, [:passthrough], transaction: fn _ -> {:error, :boom} end do
        with_mock Watchman, [:passthrough], increment: fn _ -> :ok end do
          assert {:error, :boom} = Cleaner.tick(trimmer())
          assert_called_exactly(Watchman.increment("finished_job_request_trimmer.tick.failed"), 1)
        end
      end
    end

    test "a tick that works, or is locked, does not count as failed" do
      finished_job(days_ago(10), %{request: full_request()})
      w = worker()

      with_mock Watchman, [:passthrough], increment: fn _ -> :ok end do
        assert {:ok, %{scanned: 1}} = Cleaner.tick(w)
        assert {:ok, %{scanned: 1, trimmed: 1}} = Cleaner.tick(trimmer())
        assert {:ok, %{scanned: 0}} = Cleaner.tick(w)

        holder =
          hold_lock("SELECT name FROM job_cleanup_cursors WHERE name = $1 FOR UPDATE", [
            w.cursor_name
          ])

        assert {:ok, :locked} = Cleaner.tick(w)
        release(holder)

        refute called(Watchman.increment("finished_job_cleaner.tick.failed"))
        refute called(Watchman.increment("finished_job_request_trimmer.tick.failed"))
      end
    end
  end

  describe "job_cleanup_cursors schema" do
    test "matches the github_hooks migration: timestamp(6) without time zone" do
      %{rows: rows} =
        Repo.query!("""
        SELECT column_name, data_type, datetime_precision
        FROM information_schema.columns
        WHERE table_name = 'job_cleanup_cursors' AND column_name IN ('finished_at', 'updated_at')
        ORDER BY column_name
        """)

      assert rows == [
               ["finished_at", "timestamp without time zone", 6],
               ["updated_at", "timestamp without time zone", 6]
             ]
    end
  end

  describe ".tick request trimming" do
    alias Zebra.Workers.JobRequestFactory.JobRequest

    defp full_request do
      %{
        "commands" => ["make test"],
        "files" => [JobRequest.file("/home/semaphore/.npmrc", "{SANITIZED}", "0600")],
        "env_vars" => [
          JobRequest.env_var("SEMAPHORE_GIT_SHA", "4f3b2a1"),
          JobRequest.env_var("SEMAPHORE_JOB_ID", "job-id"),
          JobRequest.env_var("MY_SECRET", "{SANITIZED}", encode_to_base64: false)
        ]
      }
    end

    defp git_only_request do
      %{"env_vars" => [JobRequest.env_var("SEMAPHORE_GIT_SHA", "4f3b2a1")]}
    end

    test "reduces the request of jobs finished before the cutoff to their git env vars" do
      old = finished_job(days_ago(10), %{request: full_request()})

      assert {:ok, %{scanned: 1, trimmed: 1}} = Cleaner.tick(trimmer())

      assert Job.reload(old).request == git_only_request()
    end

    test "keeps the old request shape" do
      git_var = %{
        "name" => "SEMAPHORE_GIT_BRANCH",
        "unencrypted_content" => Base.encode64("main")
      }

      old =
        finished_job(days_ago(10), %{
          request: %{
            "commands" => ["x"],
            "environment_variables" => [
              git_var,
              %{"name" => "A", "unencrypted_content" => "Yg=="}
            ]
          }
        })

      run_to_completion(trimmer())

      assert Job.reload(old).request == %{"environment_variables" => [git_var]}
    end

    test "leaves the request of recent and running jobs untouched" do
      recent = finished_job(days_ago(2), %{request: full_request()})
      {:ok, running} = Support.Factories.Job.create(:started, %{request: full_request()})

      {:ok, odd} =
        Support.Factories.Job.create(:started, %{
          request: full_request(),
          finished_at: days_ago(9)
        })

      assert %{trimmed: 0} = run_to_completion(trimmer())

      for job <- [recent, running, odd] do
        assert Job.reload(job).request == full_request()
      end
    end

    test "a second full pass changes nothing" do
      for d <- 5..7, do: finished_job(days_ago(d), %{request: full_request()})
      finished_job(days_ago(8), %{request: nil})
      finished_job(days_ago(9), %{request: %{}})

      assert %{scanned: 5, trimmed: 3} = run_to_completion(trimmer())

      Repo.delete_all("job_cleanup_cursors")

      assert %{scanned: 5, trimmed: 0} = run_to_completion(trimmer())
    end

    test "a second :request cursor over the same rows trims nothing" do
      jobs = for d <- 5..9, do: finished_job(days_ago(d), %{request: full_request()})

      assert %{scanned: 5, trimmed: 5} = run_to_completion(trimmer())

      assert %{scanned: 5, trimmed: 0} =
               run_to_completion(trimmer(cursor_name: "finished_job_request_backfill"))

      assert Enum.all?(jobs, &(Job.reload(&1).request == git_only_request()))
    end

    test "respects the batch size" do
      for d <- 10..14, do: finished_job(days_ago(d), %{request: full_request()})

      assert {:ok, %{scanned: 2, trimmed: 2}} = Cleaner.tick(trimmer(batch_size: 2))
    end

    test "a row claimed by retention is not waited on, and is gone on the next tick" do
      first =
        finished_job(days_ago(10), %{
          request: full_request(),
          agent_auth_token: nil,
          private_ssh_key: nil
        })

      second =
        finished_job(days_ago(10), %{
          request: full_request(),
          agent_auth_token: nil,
          private_ssh_key: nil
        })

      victim = Enum.max_by([first, second], & &1.id)
      survivor = Enum.min_by([first, second], & &1.id)

      parent = self()

      # claims and deletes the row like JobDeletionPolicyWorker does, holding the
      # lock until after the cleaner has read the batch
      deleter =
        Task.async(fn ->
          Repo.transaction(fn ->
            Repo.query!("SELECT id FROM jobs WHERE id = $1 FOR UPDATE", [
              Ecto.UUID.dump!(victim.id)
            ])

            send(parent, :claimed)
            Process.sleep(1_000)
            Repo.query!("DELETE FROM jobs WHERE id = $1", [Ecto.UUID.dump!(victim.id)])
          end)
        end)

      assert_receive :claimed, 5_000

      # the claimed row cuts the batch: the rows before it are trimmed, the
      # cursor stops before it
      assert {:ok, %{scanned: 1, trimmed: 1, trim_skipped: 0, trim_gone: 0, lock_skipped: 1}} =
               Cleaner.tick(trimmer())

      Task.await(deleter, 10_000)

      assert Job.reload(survivor).request == git_only_request()
      assert {:error, :not_found} = Job.find(victim.id)

      # the deleted row is no longer there to block the cursor
      assert {:ok, %{scanned: 0, lock_skipped: 0}} = Cleaner.tick(trimmer())
    end

    test "does not trim when the git env vars served by the API would change" do
      git_var = %{
        "name" => "SEMAPHORE_GIT_BRANCH",
        "unencrypted_content" => Base.encode64("main")
      }

      # both keys: the API reads env_vars (no git vars here) and ignores the
      # legacy key, but the trim would keep only the legacy git var
      both = %{
        "commands" => ["x"],
        "env_vars" => [JobRequest.env_var("SEMAPHORE_JOB_ID", "id")],
        "environment_variables" => [git_var]
      }

      # a value the API cannot decode
      broken = %{
        "commands" => ["x"],
        "env_vars" => [%{"name" => "SEMAPHORE_GIT_SHA", "value" => "not base64!"}]
      }

      jobs = [
        finished_job(days_ago(10), %{request: both}),
        finished_job(days_ago(11), %{request: broken})
      ]

      assert %{trimmed: 0} = run_to_completion(trimmer())
      assert Enum.map(jobs, &Job.reload(&1).request) == [both, broken]
    end

    test "a job with a trimmed request can still be copied for a rebuild" do
      {:ok, task} = Support.Factories.Task.create()
      old = finished_job(days_ago(10), %{request: full_request(), build_id: task.id})

      run_to_completion(trimmer())

      assert {:ok, copy} = Job.create_copy(Job.reload(old), Ecto.UUID.generate())
      assert copy.original_job_id == old.id
      assert copy.request == git_only_request()
      assert copy.spec == Job.reload(old).spec
    end

    # A copy keeps the original's finished_at, so a rebuild that read the
    # original just before a tick trimmed it inserts a copy behind the cursor.
    test "a copy that lands behind the cursor gets the trimmed request" do
      old = finished_job(days_ago(10), %{request: full_request()})
      read_before_the_tick = Job.reload(old)

      run_to_completion(trimmer())
      assert Job.reload(old).request == git_only_request()

      assert {:ok, copy} = Job.create_copy(read_before_the_tick, Ecto.UUID.generate())
      assert copy.request == git_only_request()
      assert Job.reload(copy).request == git_only_request()
    end

    test "a copy keeps the full request where the worker never ran" do
      old = finished_job(days_ago(10), %{request: full_request()})

      assert {:ok, copy} = Job.create_copy(Job.reload(old), Ecto.UUID.generate())
      assert Job.reload(copy).request == full_request()
    end

    test "a copy ahead of the cursor keeps the full request until the cursor gets there" do
      {:ok, _} = Cleaner.tick(trimmer())
      past_cutoff = finished_job(days_ago(10), %{request: full_request()})
      recent = finished_job(days_ago(2), %{request: full_request()})

      copies =
        for original <- [past_cutoff, recent] do
          {:ok, copy} = Job.create_copy(Job.reload(original), Ecto.UUID.generate())
          assert Job.reload(copy).request == full_request()
          copy
        end

      run_to_completion(trimmer(cutoff_days: 1))

      for copy <- copies, do: assert(Job.reload(copy).request == git_only_request())
    end

    test "a copy up to an hour ahead of the cursor is trimmed, further ahead it is not" do
      finished_job(days_ago(10), %{request: full_request()})
      run_to_completion(trimmer())

      in_margin = finished_job(days_ago(10, -1800), %{request: full_request()})
      outside_margin = finished_job(days_ago(10, -7200), %{request: full_request()})

      assert {:ok, trimmed} = Job.create_copy(Job.reload(in_margin), Ecto.UUID.generate())
      assert {:ok, kept} = Job.create_copy(Job.reload(outside_margin), Ecto.UUID.generate())

      assert Job.reload(trimmed).request == git_only_request()
      assert Job.reload(kept).request == full_request()
    end

    test "a copy keeps the full request when the cursors table does not exist" do
      old = finished_job(days_ago(10), %{request: full_request()})
      run_to_completion(trimmer())
      original = old |> Job.reload() |> Map.put(:request, full_request())

      assert {:error, :done} =
               Repo.transaction(fn ->
                 Repo.query!("DROP TABLE job_cleanup_cursors")

                 assert Cleaner.copy_request(original) == full_request()
                 # the surrounding transaction is still usable
                 assert %{rows: [[1]]} = Repo.query!("SELECT 1")

                 Repo.rollback(:done)
               end)

      assert Cleaner.copy_request(original) == git_only_request()
    end

    test "a copy keeps the full request when the git env vars served by the API would change" do
      both = %{
        "commands" => ["x"],
        "env_vars" => [JobRequest.env_var("SEMAPHORE_JOB_ID", "id")],
        "environment_variables" => [
          %{"name" => "SEMAPHORE_GIT_BRANCH", "unencrypted_content" => Base.encode64("main")}
        ]
      }

      old = finished_job(days_ago(10), %{request: both})
      run_to_completion(trimmer())

      assert {:ok, copy} = Job.create_copy(Job.reload(old), Ecto.UUID.generate())
      assert Job.reload(copy).request == both
    end

    test "each mode only touches its own columns" do
      old = finished_job(days_ago(10), %{request: full_request()})

      assert %{cleaned: 1, trimmed: 0} = run_to_completion(worker())
      reloaded = Job.reload(old)
      assert reloaded.request == full_request()
      assert is_nil(reloaded.agent_auth_token)

      Repo.update_all(from(j in Job, where: j.id == ^old.id),
        set: [agent_auth_token: "lol", private_ssh_key: @ssh_key]
      )

      assert %{cleaned: 0, trimmed: 1} = run_to_completion(trimmer())
      reloaded = Job.reload(old)
      assert reloaded.request == git_only_request()
      assert reloaded.agent_auth_token == "lol"
      assert reloaded.private_ssh_key == @ssh_key
    end

    test "the two modes walk with their own cutoffs and cursors" do
      ten_days = finished_job(days_ago(10), %{request: full_request()})
      forty_days = finished_job(days_ago(40), %{request: full_request()})

      assert %{scanned: 2, cleaned: 2} = run_to_completion(worker(cutoff_days: 3))
      assert %{scanned: 1, trimmed: 1} = run_to_completion(trimmer(cutoff_days: 30))

      # credentials cleared on both, request trimmed only past 30 days
      assert Enum.all?([ten_days, forty_days], &is_nil(Job.reload(&1).agent_auth_token))
      assert Job.reload(ten_days).request == full_request()
      assert Job.reload(forty_days).request == git_only_request()

      assert cursor("finished_job_cleaner") != cursor("finished_job_request_trimmer")

      # the trimmer's cursor picks the 10 day old job up once it is past its cutoff
      assert %{trimmed: 1} = run_to_completion(trimmer(cutoff_days: 5))
      assert Job.reload(ten_days).request == git_only_request()
    end

    test "writes a full batch in one statement" do
      jobs = for d <- 10..19, do: finished_job(days_ago(d), %{request: full_request()})

      assert {:ok, %{scanned: 10, trimmed: 10, trim_gone: 0}} = Cleaner.tick(trimmer())
      assert Enum.all?(jobs, &(Job.reload(&1).request == git_only_request()))
    end

    test "reports its own metrics" do
      finished_job(days_ago(10), %{request: full_request()})

      with_mock Watchman, [:passthrough],
        submit: fn _, _ -> :ok end,
        submit: fn _, _, _ -> :ok end do
        assert {:ok, %{scanned: 1, trimmed: 1}} = Cleaner.tick(trimmer())

        assert_called(Watchman.submit("finished_job_request_trimmer.scanned", 1, :count))
        assert_called(Watchman.submit("finished_job_request_trimmer.trimmed", 1, :count))
        assert_called(Watchman.submit("finished_job_request_trimmer.trim_skipped", 0, :count))
        assert_called(Watchman.submit("finished_job_request_trimmer.trim_gone", 0, :count))
        assert_called(Watchman.submit("finished_job_request_trimmer.lock_skipped", 0, :count))
        assert_called(Watchman.submit("finished_job_request_trimmer.cursor_lag_seconds", :_))
        refute called(Watchman.submit("finished_job_cleaner.scanned", :_, :_))
      end
    end
  end

  describe ".naptime" do
    test "short nap while full batches keep coming, long nap otherwise" do
      w = worker(batch_size: 10, naptime: 1_000, longnaptime: 600_000)

      assert Cleaner.naptime(w, {:ok, %{scanned: 10, cleaned: 3, trimmed: 0}}) == 1_000
      assert Cleaner.naptime(w, {:ok, %{scanned: 9, cleaned: 9}}) == 600_000
      assert Cleaner.naptime(w, {:ok, %{scanned: 0, cleaned: 0}}) == 600_000
      assert Cleaner.naptime(w, {:ok, :locked}) == 600_000
      assert Cleaner.naptime(w, {:ok, %{scanned: 3, cleaned: 3, lock_skipped: 1}}) == 1_000
      assert Cleaner.naptime(w, {:ok, %{scanned: 3, cleaned: 3, lock_skipped: 0}}) == 600_000
      assert Cleaner.naptime(w, {:error, :boom}) == 600_000
    end
  end

  describe ".build" do
    test "accepts a valid configuration" do
      assert {:ok, %Cleaner{cutoff_days: 3, batch_size: 250, naptime: 1000, longnaptime: 5}} =
               Cleaner.build(cutoff_days: 3, batch_size: 250, naptime: 1000, longnaptime: 5)
    end

    test "defaults to the credentials mode and its cursor" do
      assert {:ok, %Cleaner{mode: :credentials, cursor_name: "finished_job_cleaner"}} =
               Cleaner.build(cutoff_days: 3, batch_size: 250, naptime: 1000, longnaptime: 5)

      assert {:ok, %Cleaner{mode: :request, cursor_name: "finished_job_request_trimmer"}} =
               Cleaner.build(
                 mode: :request,
                 cutoff_days: 30,
                 batch_size: 250,
                 naptime: 1000,
                 longnaptime: 5
               )
    end

    test "rejects an unknown mode" do
      assert {:error, _} =
               Cleaner.build(
                 mode: :spec,
                 cutoff_days: 3,
                 batch_size: 250,
                 naptime: 1000,
                 longnaptime: 5
               )
    end

    test "starts new cursors at the cutoff by default" do
      assert {:ok, %Cleaner{first_start: :cutoff}} =
               Cleaner.build(cutoff_days: 3, batch_size: 250, naptime: 1000, longnaptime: 5)

      assert {:ok, %Cleaner{first_start: :cutoff}} =
               Cleaner.build(
                 mode: :request,
                 cutoff_days: 3,
                 batch_size: 250,
                 naptime: 1000,
                 longnaptime: 5
               )

      assert {:error, _} =
               Cleaner.build(
                 cutoff_days: 3,
                 batch_size: 250,
                 naptime: 1000,
                 longnaptime: 5,
                 first_start: :yesterday
               )
    end

    test "rejects missing or non positive values" do
      base = [cutoff_days: 3, batch_size: 250, naptime: 1000, longnaptime: 5]

      for key <- [:cutoff_days, :batch_size, :naptime, :longnaptime] do
        assert {:error, _} = Cleaner.build(Keyword.put(base, key, 0))
        assert {:error, _} = Cleaner.build(Keyword.delete(base, key))
      end
    end
  end
end
