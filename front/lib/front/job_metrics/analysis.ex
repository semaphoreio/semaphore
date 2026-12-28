defmodule Front.JobMetrics.Analysis do
  @moduledoc """
  Per-command analysis of one job from its stripped metrics entries.

  Entries: `meta` (ncpu, mem_total), `s` samples (cpu and mem are levels, disk/network
  bytes, ops and packets are deltas since the previous sample), `cmd_started`,
  `cmd_finished` and `job_finished` events. Job facts (machine type, timeline, result)
  come from the job itself, passed in as `ctx`.
  """

  @gib 1_073_741_824

  # vCPU and memory per machine type, used for size suggestions.
  @machines %{
    "e1-standard-2" => {2, 4 * @gib},
    "e1-standard-4" => {4, 8 * @gib},
    "e1-standard-8" => {8, 16 * @gib},
    "e2-standard-2" => {2, 8 * @gib},
    "e2-standard-4" => {4, 16 * @gib},
    "f1-standard-2" => {2, 8 * @gib},
    "f1-standard-4" => {4, 16 * @gib}
  }

  @series_cols ~w(cpu mem dr dw dro dwo rx tx rxp txp)
  @rate_cols ~w(dr dw dro dwo rx tx rxp txp)
  @default_interval_s 2.0
  @max_interval_s 10.0

  def run(entries, ctx, history \\ nil) do
    samples =
      entries
      |> Enum.filter(&(&1["type"] == "s" and is_integer(&1["t"])))
      |> Enum.sort_by(& &1["t"])

    meta = Enum.find(entries, %{}, &(&1["type"] == "meta"))
    fin = Enum.find(entries, &(&1["type"] == "job_finished"))
    t0 = ctx[:started_ms] || first_t(entries)
    t_end = end_ms(entries, fin, ctx, t0)

    {cat_ncpu, cat_mem} = Map.get(@machines, ctx[:machine_type] || "", {2, 8 * @gib})
    ncpu = num_or(meta["ncpu"], cat_ncpu)
    mem_total = num_or(meta["mem_total"], cat_mem)

    rollups = ctx[:rollups] || %{}

    commands =
      entries
      |> commands(samples, t0, t_end, ncpu)
      |> apply_command_rollups(rollups[:commands] || [])
      |> dominant()
      |> attach_history(history)

    duration_s = max((t_end - t0) / 1000, 0)

    job =
      job_totals(samples, commands, ctx, fin, %{
        ncpu: ncpu,
        mem_total: mem_total,
        duration_s: duration_s,
        t0: t0
      })
      |> apply_job_rollups(rollups[:job] || %{})

    %{
      job: job,
      commands: commands,
      series: series(samples, t0),
      verdict: verdict(job, commands, history),
      callouts: callouts(job, commands),
      downloads: downloads(commands),
      history: history_summary(history, job)
    }
  end

  defp job_totals(samples, commands, ctx, fin, base) do
    cpu = Enum.map(samples, &num(&1["cpu"]))

    mem_max =
      samples |> Enum.map(& &1["mem"]) |> Enum.reject(&is_nil/1) |> Enum.max(fn -> nil end)

    %{
      machine_type: ctx[:machine_type],
      ncpu: base.ncpu,
      mem_total: base.mem_total,
      duration_s: base.duration_s,
      result: ctx[:result],
      running: ctx[:running] == true,
      partial: ctx[:running] != true and is_nil(fin),
      started_ms: base.t0,
      cpu_p50: pct(cpu, 0.5),
      cpu_p95: pct(cpu, 0.95),
      mem_max: mem_max,
      mem_ratio: mem_max && base.mem_total > 0 && mem_max / base.mem_total,
      rx: sum(samples, "rx"),
      tx: sum(samples, "tx"),
      dr: sum(samples, "dr"),
      dw: sum(samples, "dw"),
      core_s: core_seconds(samples, base.ncpu),
      idle_s: commands |> Enum.map(& &1.idle_s) |> Enum.reduce(0.0, &+/2) |> Float.round(1),
      samples: length(samples)
    }
  end

  defp first_t(entries) do
    entries |> Enum.map(& &1["t"]) |> Enum.filter(&is_integer/1) |> Enum.min(fn -> 0 end)
  end

  defp end_ms(entries, fin, ctx, t0) do
    last = entries |> Enum.map(& &1["t"]) |> Enum.filter(&is_integer/1) |> Enum.max(fn -> t0 end)

    cond do
      fin && is_integer(fin["t"]) -> fin["t"]
      ctx[:running] != true && is_integer(ctx[:finished_ms]) -> max(ctx[:finished_ms], last)
      true -> last
    end
  end

  # ---------------------------------------------------------------- rollups

  # Totals the metrics service computed from every sample replace the ones computed here, which
  # may come from a downsampled series.
  @job_rollups [
    {"ncpu", :ncpu},
    {"mem_total_bytes", :mem_total},
    {"cpu_p50", :cpu_p50},
    {"cpu_p95", :cpu_p95},
    {"cpu_core_s", :core_s},
    {"mem_max_bytes", :mem_max},
    {"mem_max_ratio", :mem_ratio},
    {"disk_read_bytes", :dr},
    {"disk_write_bytes", :dw},
    {"rx_bytes", :rx},
    {"tx_bytes", :tx}
  ]

  @command_rollups [
    {"duration_ms", :dur_ms},
    {"cpu_avg", :cpu_avg},
    {"cpu_p95", :cpu_p95},
    {"mem_max_bytes", :mem_max},
    {"disk_read_bytes", :dr},
    {"disk_write_bytes", :dw},
    {"rx_bytes", :rx},
    {"tx_bytes", :tx}
  ]

  defp apply_job_rollups(job, r) when map_size(r) == 0, do: job
  defp apply_job_rollups(job, r), do: overlay(job, r, @job_rollups)

  defp apply_command_rollups(commands, []), do: commands

  defp apply_command_rollups(commands, rollups) do
    by_idx = Map.new(rollups, &{&1["idx"], &1})

    Enum.map(commands, fn c ->
      case Map.get(by_idx, c.idx) do
        nil -> c
        r -> overlay(c, r, @command_rollups)
      end
    end)
  end

  defp overlay(target, source, mapping) do
    Enum.reduce(mapping, target, fn {from, to}, acc ->
      case Map.get(source, from) do
        v when is_number(v) -> Map.put(acc, to, v)
        _ -> acc
      end
    end)
  end

  # ---------------------------------------------------------------- commands

  defp commands(entries, samples, t0, t_end, ncpu) do
    ends = for %{"type" => "cmd_finished"} = e <- entries, into: %{}, do: {e["ci"], e}
    by_ci = Enum.group_by(samples, & &1["ci"])

    entries
    |> Enum.filter(
      &(&1["type"] == "cmd_started" and is_integer(&1["ci"]) and is_integer(&1["t"]))
    )
    |> Enum.uniq_by(& &1["ci"])
    |> Enum.sort_by(& &1["ci"])
    |> Enum.map(fn cs ->
      command(cs, Map.get(ends, cs["ci"]), Map.get(by_ci, cs["ci"], []), t0, t_end, ncpu)
    end)
  end

  defp command(cs, ce, ss, t0, t_end, ncpu) do
    dur_ms = if ce && is_integer(ce["dur_ms"]), do: ce["dur_ms"], else: max(t_end - cs["t"], 0)
    dur_s = max(dur_ms / 1000, 0.001)
    cpu = Enum.map(ss, &num(&1["cpu"]))
    idle_s = idle_seconds(ss)
    text = to_string(cs["text"] || "")

    %{
      idx: cs["ci"],
      text: text,
      exit: ce && ce["exit"],
      running: is_nil(ce),
      start_s: (cs["t"] - t0) / 1000,
      dur_ms: dur_ms,
      samples: length(ss),
      cpu_avg: avg(cpu),
      cpu_p95: pct(cpu, 0.95),
      mem_max: ss |> Enum.map(& &1["mem"]) |> Enum.reject(&is_nil/1) |> Enum.max(fn -> nil end),
      rx: sum(ss, "rx"),
      tx: sum(ss, "tx"),
      dr: sum(ss, "dr"),
      dw: sum(ss, "dw"),
      dro: opt_sum(ss, "dro"),
      dwo: opt_sum(ss, "dwo"),
      rxp: opt_sum(ss, "rxp"),
      txp: opt_sum(ss, "txp"),
      core_s: core_seconds(ss, ncpu),
      idle_s: min(idle_s, dur_s),
      bound: bound(dur_s, ss, idle_s)
    }
  end

  defp opt_sum(ss, k), do: if(Enum.any?(ss, &Map.has_key?(&1, k)), do: sum(ss, k), else: nil)

  # Dominant resource per command: CPU share vs network/disk rate relative to the job's busiest command.
  defp dominant(commands) do
    net_peak = commands |> Enum.map(&io_rate(&1, :rx, :tx)) |> Enum.max(fn -> 0 end) |> max(1)
    disk_peak = commands |> Enum.map(&io_rate(&1, :dr, :dw)) |> Enum.max(fn -> 0 end) |> max(1)

    Enum.map(commands, fn c ->
      net = io_rate(c, :rx, :tx)
      disk = io_rate(c, :dr, :dw)

      scores = %{
        "cpu" => (c.cpu_avg || 0) / 100,
        "network" => net / net_peak * min(1, net / 5_000_000),
        "disk" => disk / disk_peak * min(1, disk / 10_000_000)
      }

      {k, v} = Enum.max_by(scores, fn {_k, v} -> v end)
      Map.put(c, :dominant, if(v < 0.15, do: "idle", else: k))
    end)
  end

  defp io_rate(c, a, b), do: (Map.get(c, a, 0) + Map.get(c, b, 0)) / max(c.dur_ms / 1000, 0.001)

  defp idle?(s),
    do:
      num(s["cpu"]) < 5 and num(s["rx"]) + num(s["tx"]) + num(s["dr"]) + num(s["dw"]) < 1_048_576

  defp idle_seconds(ss) do
    ss
    |> intervals()
    |> Enum.filter(fn {s, _dt} -> idle?(s) end)
    |> Enum.map(fn {_s, dt} -> dt end)
    |> Enum.reduce(0.0, &+/2)
  end

  defp bound(dur_s, ss, _idle_s) when dur_s < 4 or ss == [], do: "short"

  defp bound(dur_s, ss, _idle_s) do
    idle_share = Enum.count(ss, &idle?/1) / length(ss)
    cpu = avg(Enum.map(ss, &num(&1["cpu"])))
    net = sum(ss, "rx") + sum(ss, "tx")
    disk = sum(ss, "dr") + sum(ss, "dw")

    cond do
      idle_share > 0.6 -> "waiting"
      cpu >= 70 -> "cpu"
      net / dur_s > 8_000_000 -> "network"
      disk / dur_s > 20_000_000 -> "disk"
      true -> "mixed"
    end
  end

  # ---------------------------------------------------------------- history

  defp attach_history(commands, %{"commands" => %{} = hist}) do
    Enum.map(commands, fn c ->
      case Map.get(hist, to_string(c.idx)) do
        %{"runs" => runs, "dur_p50_ms" => p50} = h
        when is_integer(runs) and runs >= 3 and is_number(p50) and p50 > 0 ->
          with_history(c, h, runs, p50)

        _ ->
          c
      end
    end)
  end

  defp attach_history(commands, _), do: commands

  defp with_history(c, h, runs, p50) do
    delta = (c.dur_ms - p50) / p50

    Map.merge(c, %{
      hist: %{runs: runs, p50_ms: p50, p90_ms: h["dur_p90_ms"]},
      delta_pct: Float.round(delta * 100, 1),
      flag: history_flag(c, delta, p50),
      repeated_download: repeated_download?(c, h)
    })
  end

  defp history_flag(%{running: true}, _delta, _p50), do: nil

  defp history_flag(c, delta, p50) do
    cond do
      delta > 0.25 and c.dur_ms - p50 > 5_000 -> "regression"
      delta < -0.25 and p50 - c.dur_ms > 5_000 -> "faster"
      true -> nil
    end
  end

  defp repeated_download?(c, h) do
    num(h["rx_avg"]) > 50_000_000 and is_number(h["rx_cv"]) and h["rx_cv"] < 0.3 and
      c.rx > 50_000_000 and not cache_cmd?(c.text)
  end

  defp cache_cmd?(text), do: String.starts_with?(text || "", ["cache ", "checkout"])

  defp history_summary(%{"jobs" => %{"runs" => runs} = jobs} = h, job)
       when is_integer(runs) and runs > 0 do
    p50 = jobs["dur_p50_s"]

    %{
      available: true,
      runs: runs,
      window_days: h["window_days"],
      dur_p50_s: p50,
      delta_pct:
        if(is_number(p50) and p50 > 0, do: Float.round((job.duration_s - p50) / p50 * 100, 1))
    }
  end

  defp history_summary(_, _job), do: %{available: false}

  # ---------------------------------------------------------------- series

  # Columnar series for the charts. Counters become per-second rates. Columns absent from
  # every sample are omitted.
  defp series(samples, t0) do
    rows = intervals(samples)
    present = Enum.filter(@series_cols, fn c -> Enum.any?(samples, &Map.has_key?(&1, c)) end)

    cols =
      Map.new(present, fn c ->
        {c, Enum.map(rows, fn {s, dt} -> series_value(s[c], c, dt) end)}
      end)

    Map.merge(cols, %{
      "t" => Enum.map(rows, fn {s, _} -> Float.round((s["t"] - t0) / 1000, 2) end),
      "ci" => Enum.map(rows, fn {s, _} -> s["ci"] end)
    })
  end

  defp series_value(nil, _c, _dt), do: nil
  defp series_value(v, c, dt) when c in @rate_cols, do: Float.round(num(v) / dt, 1)
  defp series_value(v, _c, _dt), do: v

  # Each sample with the seconds it covers (time since the previous sample).
  defp intervals(samples) do
    {rows, _} =
      Enum.map_reduce(samples, nil, fn s, prev ->
        dt =
          if prev,
            do: min(max((s["t"] - prev) / 1000, 0.001), @max_interval_s),
            else: @default_interval_s

        {{s, dt}, s["t"]}
      end)

    rows
  end

  # ---------------------------------------------------------------- verdict

  @doc "Machine size suggestion. With history, the p90 across previous runs is the reference."
  def verdict(job, commands, history) do
    hist_jobs = is_map(history) && history["jobs"]
    use_hist = is_map(hist_jobs) and num(hist_jobs["runs"]) >= 3

    cpu_ref = if use_hist, do: max_num(hist_jobs["cpu_p95_p90"], job.cpu_p95), else: job.cpu_p95

    mem_ref =
      if use_hist, do: max_num(hist_jobs["mem_ratio_max"], job.mem_ratio), else: job.mem_ratio

    base = %{
      machine_type: job.machine_type,
      basis:
        if(use_hist, do: "#{hist_jobs["runs"]} previous runs and this one", else: "this run only"),
      cpu_ref: cpu_ref,
      mem_ref: mem_ref
    }

    Map.merge(base, decide(job, commands, cpu_ref, mem_ref))
  end

  defp decide(%{running: true}, _commands, _cpu_ref, _mem_ref),
    do: %{action: "unknown", reason: "The job is still running."}

  defp decide(_job, _commands, cpu_ref, mem_ref)
       when not is_number(cpu_ref) or not is_number(mem_ref),
       do: %{action: "unknown", reason: "Not enough samples."}

  defp decide(job, commands, cpu_ref, mem_ref) do
    up = sibling(job.machine_type, job.ncpu * 2)
    down = sibling(job.machine_type, div(job.ncpu, 2))

    cpu_bound_s =
      commands
      |> Enum.filter(&(&1.bound == "cpu"))
      |> Enum.map(fn c -> c.dur_ms / 1000 end)
      |> Enum.sum()

    cond do
      mem_ref > 0.9 ->
        %{
          action: "up",
          target: up,
          reason:
            "Memory peaked at #{pct_str(mem_ref)} of the machine. Out-of-memory kills and swapping start here."
        }

      cpu_ref > 90 and cpu_bound_s > job.duration_s * 0.4 and up != nil ->
        %{
          action: "up",
          target: up,
          reason:
            "CPU p95 #{round(cpu_ref)} % with #{round(cpu_bound_s)} s of CPU-bound commands."
        }

      cpu_ref < 30 and mem_ref < 0.4 and down != nil ->
        %{
          action: "down",
          target: down,
          reason:
            "CPU p95 #{round(cpu_ref)} % and memory peak #{pct_str(mem_ref)}: a smaller machine would likely do."
        }

      true ->
        %{action: "ok", reason: "CPU p95 #{round(cpu_ref)} %, memory peak #{pct_str(mem_ref)}."}
    end
  end

  defp sibling(machine_type, ncpu) when is_binary(machine_type) do
    family = machine_type |> String.split("-") |> Enum.take(2) |> Enum.join("-")

    @machines
    |> Enum.sort()
    |> Enum.find_value(fn {name, {c, _m}} ->
      if c == ncpu and String.starts_with?(name, family <> "-"), do: name
    end)
  end

  defp sibling(_, _), do: nil

  # ---------------------------------------------------------------- callouts

  defp callouts(job, commands) do
    long = Enum.reject(commands, &(&1.bound == "short"))

    [
      top(commands, & &1.dur_ms, "Slowest", fn c ->
        "#{secs(c.dur_ms)} (#{share(c.dur_ms / 1000, job.duration_s)} of the job)"
      end),
      top(long, & &1.core_s, "Most CPU", fn c ->
        "#{round(c.core_s)} core-seconds, avg #{round(c.cpu_avg || 0)} %"
      end),
      top(long, &(&1.mem_max || 0), "Peak memory", fn c -> "#{gib(c.mem_max)} GiB" end),
      top(commands, & &1.rx, "Biggest download", fn c -> "#{mb(c.rx)} MB in #{secs(c.dur_ms)}" end),
      top(long, & &1.idle_s, "Most idle", fn c ->
        "#{round(c.idle_s)} s with CPU < 5 % and no I/O"
      end)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp top([], _f, _l, _d), do: nil

  defp top(cmds, f, label, desc) do
    c = Enum.max_by(cmds, f)
    if f.(c) > 0, do: %{label: label, idx: c.idx, text: c.text, detail: desc.(c)}, else: nil
  end

  defp downloads(commands) do
    commands
    |> Enum.filter(&(&1.rx > 50_000_000 and not cache_cmd?(&1.text)))
    |> Enum.map(fn c ->
      %{
        idx: c.idx,
        text: c.text,
        bytes: c.rx,
        repeated: Map.get(c, :repeated_download, false),
        runs: get_in(c, [:hist, :runs])
      }
    end)
  end

  # ---------------------------------------------------------------- summary

  @doc "Compact view of an analysis for the workflow page side bar and job badge."
  def summary(a) do
    j = a.job
    cmds = a.commands
    total_ms = max(j.duration_s * 1000, 1)

    %{
      job:
        Map.take(j, [
          :machine_type,
          :ncpu,
          :mem_total,
          :duration_s,
          :result,
          :running,
          :partial,
          :cpu_p50,
          :cpu_p95,
          :mem_max,
          :mem_ratio,
          :rx,
          :tx,
          :dr,
          :dw,
          :core_s,
          :idle_s
        ]),
      verdict: a.verdict,
      history: a.history,
      truncated: Map.get(a, :truncated, false),
      badge: badge(a),
      commands: Enum.map(cmds, &summary_command/1),
      top:
        cmds
        |> Enum.sort_by(& &1.dur_ms, :desc)
        |> Enum.take(3)
        |> Enum.map(fn c ->
          %{
            idx: c.idx,
            text: c.text,
            dur_ms: c.dur_ms,
            share_pct: round(c.dur_ms / total_ms * 100),
            dominant: c.dominant,
            flag: Map.get(c, :flag),
            delta_pct: Map.get(c, :delta_pct)
          }
        end),
      regressions:
        cmds
        |> Enum.filter(&(Map.get(&1, :flag) == "regression"))
        |> Enum.map(&Map.take(&1, [:idx, :text, :delta_pct])),
      downloads: a.downloads,
      spark: spark(a.series, 90)
    }
  end

  defp summary_command(c) do
    Map.take(c, [
      :idx,
      :text,
      :start_s,
      :dur_ms,
      :dominant,
      :cpu_avg,
      :cpu_p95,
      :exit,
      :running,
      :mem_max,
      :rx,
      :tx,
      :dr,
      :dw,
      :core_s,
      :flag,
      :delta_pct,
      :bound
    ])
  end

  @doc "One short badge for a job box: history delta first, then size suggestion, else nothing."
  def badge(a) do
    h = a.history

    cond do
      h[:available] && is_number(h[:delta_pct]) && abs(h.delta_pct) >= 10 ->
        history_badge(h)

      a.verdict.action == "up" ->
        %{text: "↑size", title: "Larger machine suggested: #{a.verdict.reason}", tone: "bad"}

      a.verdict.action == "down" ->
        %{text: "↓size", title: "Smaller machine suggested: #{a.verdict.reason}", tone: "good"}

      true ->
        nil
    end
  end

  defp history_badge(h) do
    slower = h.delta_pct > 0
    d = abs(round(h.delta_pct))

    %{
      text: "#{if slower, do: "+", else: "−"}#{d}%",
      title:
        "#{d}% #{if slower, do: "slower", else: "faster"} than the median of #{h.runs} previous runs",
      tone: if(slower, do: "bad", else: "good")
    }
  end

  # Downsample the columnar series to at most n points (bucket max keeps peaks visible).
  defp spark(series, n) do
    len = length(series["t"] || [])
    step = max(1, ceil(len / n))

    series
    |> Map.take(~w(t cpu mem rx tx dr dw))
    |> Map.new(fn {k, vals} ->
      {k, vals |> Enum.chunk_every(step) |> Enum.map(&bucket(&1, k))}
    end)
  end

  defp bucket(chunk, k) do
    case Enum.reject(chunk, &is_nil/1) do
      [] -> nil
      xs when k == "t" -> hd(xs)
      xs -> Enum.max(xs)
    end
  end

  # ---------------------------------------------------------------- helpers

  defp core_seconds(samples, ncpu) do
    samples
    |> intervals()
    |> Enum.reduce(0.0, fn {s, dt}, acc -> acc + num(s["cpu"]) / 100 * ncpu * dt end)
    |> Float.round(1)
  end

  defp num(v) when is_number(v), do: v
  defp num(_), do: 0

  defp num_or(v, _default) when is_number(v) and v > 0, do: v
  defp num_or(_v, default), do: default

  defp sum(samples, k), do: samples |> Enum.map(&num(&1[k])) |> Enum.sum()
  defp avg([]), do: nil
  defp avg(xs), do: Enum.sum(xs) / length(xs)

  def pct([], _p), do: nil

  def pct(xs, p) do
    xs = Enum.sort(xs)
    k = (length(xs) - 1) * p
    f = trunc(k)
    c = min(f + 1, length(xs) - 1)
    a = Enum.at(xs, f)
    a + (Enum.at(xs, c) - a) * (k - f)
  end

  defp max_num(a, b) when is_number(a) and is_number(b), do: max(a, b)
  defp max_num(a, _b) when is_number(a), do: a
  defp max_num(_a, b), do: b

  defp pct_str(r), do: "#{round(r * 100)} %"
  defp secs(ms), do: "#{Float.round(ms / 1000, 1)} s"
  defp share(_s, total) when total <= 0, do: "-"
  defp share(s, total), do: "#{round(s / total * 100)} %"
  defp mb(b), do: round(b / 1.0e6)
  defp gib(nil), do: "-"
  defp gib(b), do: Float.round(b / @gib, 2)
end
