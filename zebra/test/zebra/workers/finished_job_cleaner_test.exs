defmodule Zebra.Workers.FinishedJobCleanerTest do
  use Zebra.DataCase

  alias Zebra.LegacyRepo, as: Repo
  alias Zebra.Models.Job
  alias Zebra.Workers.FinishedJobCleaner, as: Cleaner

  @ssh_key "fake-debug-ssh-key"

  # DataCase truncates jobs between tests but not the cursor table
  setup do
    Repo.delete_all("job_cleanup_cursors")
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

  defp run_to_completion(worker, acc \\ %{scanned: 0, cleaned: 0, ticks: 0}) do
    {:ok, stats} = Cleaner.tick(worker)

    acc = %{
      scanned: acc.scanned + stats.scanned,
      cleaned: acc.cleaned + stats.cleaned,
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

  defp cursor(name \\ "finished_job_cleaner") do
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
      before = cursor()

      holder =
        hold_lock("SELECT name FROM job_cleanup_cursors WHERE name = $1 FOR UPDATE", [
          "finished_job_cleaner"
        ])

      with_mock Watchman, [:passthrough], increment: fn _ -> :ok end do
        assert {:ok, :locked} = Cleaner.tick(w)
        assert_called_exactly(Watchman.increment("finished_job_cleaner.locked"), 1)
      end

      release(holder)

      assert cursor() == before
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

  describe ".naptime" do
    test "short nap while full batches keep coming, long nap otherwise" do
      w = worker(batch_size: 10, naptime: 1_000, longnaptime: 600_000)

      assert Cleaner.naptime(w, {:ok, %{scanned: 10, cleaned: 3}}) == 1_000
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

    test "starts new cursors at the cutoff by default" do
      assert {:ok, %Cleaner{first_start: :cutoff}} =
               Cleaner.build(cutoff_days: 3, batch_size: 250, naptime: 1000, longnaptime: 5)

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
