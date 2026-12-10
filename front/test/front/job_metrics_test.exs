defmodule Front.JobMetricsTest do
  use ExUnit.Case, async: false

  import Mock

  alias Front.JobMetrics
  alias Front.JobMetrics.Analysis

  @gib 1_073_741_824
  @org_id "8f1f4a3e-1b2c-4d5e-9f00-000000000001"
  @job_id "8f1f4a3e-1b2c-4d5e-9f00-000000000002"
  @url "http://metrics.test:8080"
  @t0 1_795_644_785_000

  setup do
    Cacheman.clear(:front)
    Cachex.clear!(:feature_provider_cache)
    previous = Application.get_env(:front, :job_metrics_url)
    Application.put_env(:front, :job_metrics_url, @url)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:front, :job_metrics_url, previous),
        else: Application.delete_env(:front, :job_metrics_url)
    end)

    Support.Stubs.init()
    :ok
  end

  defp entries(opts \\ []) do
    cpu = Keyword.get(opts, :cpu, 95.0)
    mem = Keyword.get(opts, :mem, 1 * @gib)
    ncpu = Keyword.get(opts, :ncpu, 2)
    finished = Keyword.get(opts, :finished, true)

    samples =
      for i <- 1..10 do
        %{
          "type" => "s",
          "t" => @t0 + 2000 * i,
          "ci" => if(i <= 5, do: 1, else: 2),
          "cpu" => if(i <= 5, do: min(cpu, 40.0), else: cpu),
          "st" => 3.0,
          "mem" => mem,
          "dr" => 0,
          "dw" => 1_000_000,
          "dro" => 0,
          "dwo" => 10,
          "rx" => if(i <= 5, do: 30_000_000, else: 0),
          "tx" => 1000,
          "rxp" => 10,
          "txp" => 5,
          "peers" => 12,
          "udp" => 2,
          "src" => "agent",
          "av" => "v2.7.0",
          "tid" => "token-id",
          "rt" => @t0
        }
      end

    [
      %{
        "type" => "meta",
        "t" => @t0,
        "ci" => -1,
        "ncpu" => ncpu,
        "mem_total" => ncpu * 4 * @gib,
        "tid" => "x"
      },
      %{"type" => "cmd_started", "t" => @t0, "ci" => 1, "text" => "npm ci"},
      %{
        "type" => "cmd_finished",
        "t" => @t0 + 10_000,
        "ci" => 1,
        "exit" => 0,
        "dur_ms" => 10_000
      },
      %{"type" => "cmd_started", "t" => @t0 + 10_000, "ci" => 2, "text" => "npm run build"}
    ] ++
      if(finished,
        do: [
          %{
            "type" => "cmd_finished",
            "t" => @t0 + 20_000,
            "ci" => 2,
            "exit" => 0,
            "dur_ms" => 10_000
          },
          %{
            "type" => "job_finished",
            "t" => @t0 + 20_000,
            "samples_taken" => 10,
            "samples_dropped" => 0
          }
        ],
        else: []
      ) ++
      [%{"type" => "internal_debug", "t" => @t0, "secret" => "x"}] ++ samples
  end

  defp ctx(opts \\ []) do
    %{
      machine_type: Keyword.get(opts, :machine, "f1-standard-2"),
      started_ms: @t0,
      finished_ms: @t0 + 20_000,
      result: "passed",
      running: Keyword.get(opts, :running, false)
    }
  end

  defp analyze(opts \\ [], history \\ nil),
    do: entries(opts) |> JobMetrics.strip() |> Analysis.run(ctx(opts), history)

  defp response(body, code \\ 200),
    do: {:ok, %HTTPoison.Response{status_code: code, body: Jason.encode!(body)}}

  defp ok_body(overrides \\ %{}) do
    Map.merge(
      %{"job_id" => @job_id, "org_id" => @org_id, "state" => "finished", "entries" => entries()},
      overrides
    )
  end

  describe "strip/1" do
    test "drops internal fields, provenance and unknown entry types" do
      stripped = JobMetrics.strip(entries())
      sample = Enum.find(stripped, &(&1["type"] == "s"))
      meta = Enum.find(stripped, &(&1["type"] == "meta"))
      fin = Enum.find(stripped, &(&1["type"] == "job_finished"))

      for k <- ~w(st peers udp src av tid rt), do: refute(Map.has_key?(sample, k))
      refute Map.has_key?(meta, "tid")
      for k <- ~w(samples_taken samples_dropped), do: refute(Map.has_key?(fin, k))
      refute Enum.any?(stripped, &(&1["type"] == "internal_debug"))
    end

    test "keeps every field the analysis needs" do
      stripped = JobMetrics.strip(entries())
      sample = Enum.find(stripped, &(&1["type"] == "s"))

      assert Map.keys(sample) |> Enum.sort() == ~w(ci cpu dr dro dw dwo mem rx rxp t tx txp type)
      assert %{"ncpu" => 2, "mem_total" => _} = Enum.find(stripped, &(&1["type"] == "meta"))
      assert Enum.count(stripped, &(&1["type"] in ["cmd_started", "cmd_finished"])) == 4
      assert Enum.find(stripped, &(&1["type"] == "cmd_started"))["text"] == "npm ci"
    end

    test "drops values of the wrong type" do
      [entry] =
        JobMetrics.strip([
          %{"type" => "cmd_finished", "t" => @t0, "ci" => 1, "exit" => "<b>1</b>", "dur_ms" => 5}
        ])

      refute Map.has_key?(entry, "exit")
      assert entry["dur_ms"] == 5

      assert [%{"type" => "cmd_started"} = e] =
               JobMetrics.strip([%{"type" => "cmd_started", "ci" => 1, "text" => 1}])

      refute Map.has_key?(e, "text")
      assert JobMetrics.strip([%{"no" => "type"}, "garbage", nil]) == []
      assert JobMetrics.strip(nil) == []
    end
  end

  describe "enabled?/1" do
    setup do
      Support.Stubs.build_shared_factories()
      {:ok, org_id: Support.Stubs.DB.first(:organizations).id}
    end

    test "false when the feature is off for the organization", %{org_id: org_id} do
      Support.Stubs.Feature.disable_feature(org_id, :job_resource_metrics)
      Cachex.clear!(:feature_provider_cache)
      refute JobMetrics.enabled?(org_id)
    end

    test "true when the feature is on and the service is configured", %{org_id: org_id} do
      Support.Stubs.Feature.enable_feature(org_id, :job_resource_metrics)
      assert JobMetrics.enabled?(org_id)
    end

    test "false without a configured service, even with the feature on", %{org_id: org_id} do
      Support.Stubs.Feature.enable_feature(org_id, :job_resource_metrics)
      Application.put_env(:front, :job_metrics_url, "")
      refute JobMetrics.enabled?(org_id)
    end

    test "false without an organization" do
      refute JobMetrics.enabled?(nil)
      refute JobMetrics.enabled?("")
    end
  end

  describe "fetch/2" do
    test "asks for the job scoped to the organization and strips the entries" do
      with_mock HTTPoison, get: fn _url, _headers, _opts -> response(ok_body()) end do
        assert {:ok, %{state: "finished", entries: stripped, history: nil}} =
                 JobMetrics.fetch(@org_id, @job_id)

        refute Enum.any?(stripped, &Map.has_key?(&1, "st"))

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{@job_id}/metrics?org_id=#{@org_id}&points=600",
            :_,
            :_
          )
        )
      end
    end

    test "passes since through and returns the cursor" do
      body = ok_body(%{"state" => "running", "cursor" => "1795644785000-7"})

      with_mock HTTPoison, get: fn _url, _headers, _opts -> response(body) end do
        assert {:ok, %{cursor: "1795644785000-7"}} =
                 JobMetrics.fetch(@org_id, @job_id, since: "1795644785000-1")

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{@job_id}/metrics?org_id=#{@org_id}&since=1795644785000-1",
            :_,
            :_
          )
        )
      end
    end

    test "a finished job paged by the service is followed until more is false" do
      [first_half, second_half] = Enum.chunk_every(entries(), div(length(entries()) + 1, 2))

      get = fn url, _headers, _opts ->
        if String.contains?(url, "since=a1") do
          response(ok_body(%{"entries" => second_half, "cursor" => "a2", "more" => false}))
        else
          response(ok_body(%{"entries" => first_half, "cursor" => "a1", "more" => true}))
        end
      end

      with_mock HTTPoison, get: get do
        assert {:ok, %{entries: all, cursor: "a2", more: false, partial: false}} =
                 JobMetrics.fetch(@org_id, @job_id)

        assert length(all) == length(JobMetrics.strip(entries()))

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{@job_id}/metrics?org_id=#{@org_id}&points=600",
            :_,
            :_
          )
        )

        assert_called(
          HTTPoison.get(
            "#{@url}/internal/v1/jobs/#{@job_id}/metrics?org_id=#{@org_id}&since=a1",
            :_,
            :_
          )
        )
      end
    end

    test "a single page is read once" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts ->
          response(ok_body(%{"cursor" => "a1", "more" => false}))
        end do
        assert {:ok, %{more: false}} = JobMetrics.fetch(@org_id, @job_id)
        assert length(call_history(HTTPoison)) == 1
      end
    end

    test "a failing later page degrades to partial, keeping what was read" do
      get = fn url, _headers, _opts ->
        if String.contains?(url, "since="),
          do: {:ok, %HTTPoison.Response{status_code: 500, body: ""}},
          else: response(ok_body(%{"cursor" => "a1", "more" => true}))
      end

      with_mock HTTPoison, get: get do
        assert {:ok, %{partial: true, entries: [_ | _]}} = JobMetrics.fetch(@org_id, @job_id)
      end
    end

    test "a failing first page is unavailable" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts ->
          {:ok, %HTTPoison.Response{status_code: 500, body: ""}}
        end do
        assert {:error, :unavailable} = JobMetrics.fetch(@org_id, @job_id)
      end
    end

    test "a running job returns its first page only; the browser follows more" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts ->
          response(ok_body(%{"state" => "running", "cursor" => "5-0", "more" => true}))
        end do
        assert {:ok, %{state: "running", more: true, cursor: "5-0", partial: false}} =
                 JobMetrics.fetch(@org_id, @job_id)

        assert length(call_history(HTTPoison)) == 1
      end
    end

    test "the read sequence stops at the overall deadline and is marked partial" do
      get = fn _url, _headers, _opts ->
        Process.sleep(40)
        response(ok_body(%{"cursor" => "a1", "more" => true}))
      end

      with_mock HTTPoison, get: get do
        assert {:ok, %{partial: true}} = JobMetrics.fetch(@org_id, @job_id, deadline_ms: 100)
        assert length(call_history(HTTPoison)) <= 3
      end
    end

    test "each request gets at most the time left before the deadline" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts ->
          response(ok_body(%{"cursor" => "a1", "more" => false}))
        end do
        JobMetrics.fetch(@org_id, @job_id, deadline_ms: 3_000)
        [{_pid, {HTTPoison, :get, [_url, _headers, opts]}, _result}] = call_history(HTTPoison)
        assert opts[:recv_timeout] <= 3_000
      end
    end

    test "with since only one page is read and more is reported" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts ->
          response(ok_body(%{"state" => "running", "cursor" => "9-0", "more" => true}))
        end do
        assert {:ok, %{more: true, cursor: "9-0"}} =
                 JobMetrics.fetch(@org_id, @job_id, since: "8-0")

        assert length(call_history(HTTPoison)) == 1
      end
    end

    test "a finished job read stops after 8 pages and is marked partial" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts ->
          response(ok_body(%{"cursor" => "a1", "more" => true}))
        end do
        assert {:ok, %{partial: true}} = JobMetrics.fetch(@org_id, @job_id)
        assert length(call_history(HTTPoison)) == 8
      end
    end

    test "rollups are read as numbers only" do
      body =
        ok_body(%{
          "job" => %{"resources" => %{"cpu_p95" => 81.5, "rx_bytes" => "<b>", "secret" => 1}},
          "commands" => [%{"idx" => 1, "rx_bytes" => 42, "text" => "x"}, %{"idx" => "2"}]
        })

      with_mock HTTPoison, get: fn _url, _headers, _opts -> response(body) end do
        assert {:ok, %{rollups: %{job: job, commands: commands}}} =
                 JobMetrics.fetch(@org_id, @job_id)

        assert job == %{"cpu_p95" => 81.5}
        assert commands == [%{"idx" => 1, "rx_bytes" => 42}]
      end
    end

    test "a malformed cursor never reaches the service; a malformed returned cursor is dropped" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts -> response(ok_body(%{"cursor" => "x y<z>"})) end do
        assert {:error, :unavailable} = JobMetrics.fetch(@org_id, @job_id, since: "a&org_id=b")
        assert_not_called(HTTPoison.get(:_, :_, :_))
        assert {:ok, %{cursor: nil}} = JobMetrics.fetch(@org_id, @job_id)
      end
    end

    test "reports a running job" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts -> response(ok_body(%{"state" => "running"})) end do
        assert {:ok, %{state: "running"}} = JobMetrics.fetch(@org_id, @job_id)
      end
    end

    test "ignores a response for another organization" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts -> response(ok_body(%{"org_id" => "another-org"})) end do
        assert {:error, :not_found} = JobMetrics.fetch(@org_id, @job_id)
      end
    end

    test "ignores a response for another job" do
      with_mock HTTPoison,
        get: fn _url, _headers, _opts -> response(ok_body(%{"job_id" => "another-job"})) end do
        assert {:error, :not_found} = JobMetrics.fetch(@org_id, @job_id)
      end
    end

    test "not found when the service has no metrics" do
      with_mock HTTPoison, get: fn _url, _headers, _opts -> response(%{}, 404) end do
        assert {:error, :not_found} = JobMetrics.fetch(@org_id, @job_id)
      end
    end

    test "unavailable when the service fails, times out or answers garbage" do
      for result <- [
            response(%{}, 500),
            {:error, %HTTPoison.Error{reason: :timeout}},
            {:ok, %HTTPoison.Response{status_code: 200, body: "not json"}},
            response(%{"job_id" => @job_id, "org_id" => @org_id, "entries" => "nope"})
          ] do
        with_mock HTTPoison, get: fn _url, _headers, _opts -> result end do
          assert {:error, :unavailable} = JobMetrics.fetch(@org_id, @job_id)
        end
      end
    end

    test "never calls the service without a configured URL or with invalid ids" do
      with_mock HTTPoison, get: fn _url, _headers, _opts -> response(ok_body()) end do
        assert {:error, :unavailable} = JobMetrics.fetch(@org_id, "../../admin")
        assert {:error, :unavailable} = JobMetrics.fetch(nil, @job_id)
        Application.delete_env(:front, :job_metrics_url)
        assert {:error, :unavailable} = JobMetrics.fetch(@org_id, @job_id)
        assert_not_called(HTTPoison.get(:_, :_, :_))
      end
    end

    test "keeps only known history fields" do
      history = %{
        "jobs" => %{"runs" => 5, "dur_p50_s" => 14.0, "secret" => 1, "cpu_p95_p90" => "<x>"},
        "commands" => %{"1" => %{"runs" => 5, "dur_p50_ms" => 9_800, "usd" => 1, "rx_avg" => "9"}},
        "window_days" => 30,
        "extra" => true
      }

      with_mock HTTPoison,
        get: fn _url, _headers, _opts -> response(ok_body(%{"history" => history})) end do
        assert {:ok, %{history: h}} = JobMetrics.fetch(@org_id, @job_id)

        assert h == %{
                 "jobs" => %{"runs" => 5, "dur_p50_s" => 14.0},
                 "commands" => %{"1" => %{"runs" => 5, "dur_p50_ms" => 9_800}},
                 "window_days" => 30
               }
      end
    end
  end

  describe "analyze/2" do
    test "job facts come from the job, resources from the entries" do
      job = %{
        machine_type: "f1-standard-2",
        state: "passed",
        timeline: %{started_at: div(@t0, 1000), finished_at: div(@t0, 1000) + 20}
      }

      a =
        JobMetrics.analyze(
          %{entries: JobMetrics.strip(entries()), history: nil, state: "finished"},
          job
        )

      assert a.job.machine_type == "f1-standard-2"
      assert a.job.result == "passed"
      assert a.job.duration_s == 20.0
      assert a.job.ncpu == 2
      refute a.job.running
    end
  end

  describe "Analysis.run/3" do
    test "works from the entries alone (no history)" do
      a = analyze()

      assert a.job.duration_s == 20.0
      assert a.job.result == "passed"
      refute a.job.partial
      assert [c1, c2] = a.commands
      assert c1.bound == "network" and c1.rx == 150_000_000
      assert c2.bound == "cpu"
      assert c1.dwo == 50
      refute Map.has_key?(c1, :hist)
      assert a.history == %{available: false}
      assert Enum.any?(a.callouts, &(&1.label == "Slowest"))
    end

    test "a running job: open command, no size verdict" do
      a = analyze(finished: false, running: true)

      assert a.job.running
      refute a.job.partial
      assert [_c1, c2] = a.commands
      assert c2.running
      assert a.verdict.action == "unknown"
    end

    test "a finished job without job_finished is partial" do
      a = analyze(finished: false)
      assert a.job.partial
    end

    test "rollups from the service replace totals computed from a downsampled series" do
      rollups = %{
        job: %{"cpu_p95" => 12.0, "rx_bytes" => 999, "mem_max_ratio" => 0.5},
        commands: [%{"idx" => 1, "rx_bytes" => 7, "cpu_avg" => 3.0}]
      }

      a = entries() |> JobMetrics.strip() |> Analysis.run(Map.put(ctx(), :rollups, rollups))
      assert a.job.cpu_p95 == 12.0 and a.job.rx == 999 and a.job.mem_ratio == 0.5
      [c1, c2] = a.commands
      assert c1.rx == 7 and c1.cpu_avg == 3.0
      assert c2.rx == 0

      refute analyze().job.cpu_p95 == 12.0
    end

    @documented ~w(e1-standard-2 e1-standard-4 e1-standard-8 e2-standard-2 e2-standard-4 f1-standard-2 f1-standard-4)

    test "size suggestions only name documented machine types" do
      for {machine, ncpu, cpu, mem} <- [
            {"f1-standard-4", 4, 95.0, round(3.0 * @gib)},
            {"f1-standard-4", 4, 50.0, round(15.5 * @gib)},
            {"f1-standard-2", 2, 95.0, round(7.6 * @gib)},
            {"e1-standard-4", 4, 95.0, round(7.6 * @gib)},
            {"f1-standard-4", 4, 10.0, @gib}
          ] do
        target = analyze(cpu: cpu, mem: mem, machine: machine, ncpu: ncpu).verdict[:target]
        assert is_nil(target) or target in @documented
      end
    end

    test "sparse entries: omitted fields count as zero, a sample with no values is kept" do
      stored = [
        %{"type" => "meta", "t" => @t0, "ci" => -1, "ncpu" => 2, "mem_total" => 8 * @gib},
        %{"type" => "s", "t" => @t0 + 2000, "ci" => -1, "src" => "agent"},
        %{"type" => "cmd_started", "t" => @t0 + 2500, "ci" => 0},
        %{"type" => "s", "t" => @t0 + 4000, "ci" => 0, "cpu" => 37.5, "mem" => @gib, "rx" => 1},
        %{"type" => "s", "t" => @t0 + 6000, "ci" => 0, "dr" => 4096},
        %{"type" => "cmd_finished", "t" => @t0 + 7000, "ci" => 0, "exit" => 255},
        %{"type" => "job_finished", "t" => @t0 + 8000, "ci" => -1}
      ]

      stripped = JobMetrics.strip(stored)
      assert Enum.count(stripped, &(&1["type"] == "s")) == 3
      refute Enum.any?(stripped, &Map.has_key?(&1, "src"))

      a = Analysis.run(stripped, ctx())
      assert a.job.samples == 3
      refute a.job.partial
      assert [c0] = a.commands
      assert c0.text == ""
      assert length(a.series["t"]) == 3
      refute Map.has_key?(a.series, "tx")
      assert a.series["rx"] == [nil, 0.5, nil]
      assert a.series["cpu"] == [nil, 37.5, nil]
    end

    test "no entries: empty analysis, no crash" do
      a = Analysis.run([], ctx())
      assert a.commands == []
      assert a.job.samples == 0
      assert a.verdict.action == "unknown"
    end

    test "series: columnar, counters as per-second rates, stripped columns absent" do
      a = analyze()
      assert length(a.series["t"]) == 10
      # 30 MB per 2 s interval -> 15 MB/s
      assert Enum.at(a.series["rx"], 1) == 15_000_000.0
      for k <- ~w(peers udp st), do: refute(Map.has_key?(a.series, k))
      assert Map.has_key?(a.series, "dro")
    end

    test "flags a regression and a repeated download from history keyed by command index" do
      history = %{
        "commands" => %{
          "1" => %{"runs" => 5, "dur_p50_ms" => 9_800, "rx_avg" => 149_000_000, "rx_cv" => 0.05},
          "2" => %{"runs" => 5, "dur_p50_ms" => 4_000, "rx_avg" => 0, "rx_cv" => nil}
        },
        "jobs" => %{
          "runs" => 5,
          "dur_p50_s" => 14.0,
          "cpu_p95_p90" => 90.0,
          "mem_ratio_max" => 0.2
        },
        "window_days" => 30
      }

      a = analyze([], history)
      [c1, c2] = a.commands

      assert c1.repeated_download and c1.flag == nil
      assert c2.flag == "regression" and not c2.repeated_download
      assert a.history.available and a.history.runs == 5
    end

    test "too few previous runs: no history flags" do
      history = %{
        "commands" => %{"2" => %{"runs" => 2, "dur_p50_ms" => 4_000}},
        "jobs" => %{"runs" => 2}
      }

      [_c1, c2] = analyze([], history).commands
      refute Map.has_key?(c2, :flag)
    end

    test "verdict: down for an idle job, up for memory pressure, ok in between, no prices" do
      down = analyze(cpu: 10.0, mem: @gib, machine: "f1-standard-4", ncpu: 4)
      assert down.verdict.action == "down" and down.verdict.target == "f1-standard-2"

      for k <- [:price_min, :run_cost, :target_cost, :delta_per_run],
          do: refute(Map.has_key?(down.verdict, k))

      smallest = analyze(cpu: 10.0, mem: div(@gib, 2))
      assert smallest.verdict.action == "ok"

      up = analyze(cpu: 50.0, mem: round(7.6 * @gib))
      assert up.verdict.action == "up" and up.verdict.target == "f1-standard-4"

      ok = analyze(cpu: 50.0, mem: 4 * @gib)
      assert ok.verdict.action == "ok"
    end
  end

  describe "summary/1 and badge/1" do
    defp hist(p50_s) do
      %{
        "commands" => %{},
        "jobs" => %{
          "runs" => 6,
          "dur_p50_s" => p50_s,
          "cpu_p95_p90" => 50.0,
          "mem_ratio_max" => 0.2
        }
      }
    end

    test "badge shows the history delta when it is at least 10 %" do
      assert %{text: "+33%", tone: "bad"} =
               JobMetrics.badge(analyze([cpu: 50.0, mem: 4 * @gib], hist(15.0)))

      assert %{text: "−20%", tone: "good"} =
               JobMetrics.badge(analyze([cpu: 50.0, mem: 4 * @gib], hist(25.0)))
    end

    test "badge falls back to the size suggestion, else nothing" do
      assert %{text: "↑size"} =
               JobMetrics.badge(analyze([cpu: 50.0, mem: round(7.6 * @gib)], hist(20.5)))

      assert JobMetrics.badge(analyze([cpu: 50.0, mem: 4 * @gib], hist(20.5))) == nil
      assert JobMetrics.badge(analyze(cpu: 50.0, mem: 4 * @gib)) == nil
    end

    test "summary is compact: top commands, downsampled sparklines" do
      s = JobMetrics.summary(analyze())

      assert length(s.top) == 2
      assert length(s.spark["t"]) <= 90
      assert Map.keys(s.spark) |> Enum.sort() == ~w(cpu dr dw mem rx t tx)
      refute Map.has_key?(s, :series)
    end
  end
end
