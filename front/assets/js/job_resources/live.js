// Live view of a running job: a model built from the stripped metrics entries, and a poller that
// asks for the entries after the last cursor every 2 s while the view is visible.

const RATE_COLS = ["dr", "dw", "dro", "dwo", "rx", "tx", "rxp", "txp"];
const LEVEL_COLS = ["cpu", "mem"];
const DEFAULT_INTERVAL_S = 2;

// Entries -> columnar series (counters as per-second rates) and commands, appendable.
export function LiveModel(job = {}) {
  const series = { t: [], ci: [] };
  LEVEL_COLS.concat(RATE_COLS).forEach((k) => (series[k] = []));
  const commands = new Map();
  let t0 = job.started_ms || null;
  let memTotal = null;
  let ncpu = null;
  let prevT = null;
  let lastT = null;
  let finished = false;

  function ingest(entries) {
    for (const e of entries || []) {
      if (!e || typeof e.t !== "number") continue;
      if (t0 == null) t0 = e.t;
      if (lastT == null || e.t > lastT) lastT = e.t;
      if (e.type === "meta") {
        memTotal = e.mem_total || memTotal;
        ncpu = e.ncpu || ncpu;
      } else if (e.type === "s") {
        if (prevT != null && e.t <= prevT) continue;
        const dt = prevT != null ? Math.max(0.001, (e.t - prevT) / 1000) : DEFAULT_INTERVAL_S;
        prevT = e.t;
        series.t.push((e.t - t0) / 1000);
        series.ci.push(e.ci);
        LEVEL_COLS.forEach((k) => series[k].push(e[k] == null ? null : e[k]));
        RATE_COLS.forEach((k) => series[k].push(e[k] == null ? null : e[k] / dt));
      } else if (e.type === "cmd_started") {
        if (!commands.has(e.ci)) commands.set(e.ci, { idx: e.ci, text: e.text || "", t: e.t, start_s: (e.t - t0) / 1000, running: true, dur_ms: 0, dominant: "idle" });
      } else if (e.type === "cmd_finished") {
        const c = commands.get(e.ci);
        if (c) Object.assign(c, { running: false, dur_ms: e.dur_ms || 0, exit: e.exit });
      } else if (e.type === "job_finished") {
        finished = true;
      }
    }
  }

  function snapshot() {
    const now = t0 != null && lastT != null ? (lastT - t0) / 1000 : 0;
    const cmds = [...commands.values()]
      .sort((a, b) => a.idx - b.idx)
      .map((c) => ({ ...c, dur_ms: c.running ? Math.max(0, lastT - c.t) : c.dur_ms }));
    const i = series.t.length - 1;
    const at = (k) => (i >= 0 ? series[k][i] : null);
    return {
      series,
      commands: cmds,
      now,
      duration: Math.max(30, now * 1.05),
      current: cmds.find((c) => c.running) || null,
      latest: { cpu: at("cpu"), mem: at("mem"), dr: at("dr"), dw: at("dw"), rx: at("rx"), tx: at("tx") },
      memTotal,
      ncpu,
      finished,
      samples: series.t.length,
    };
  }

  ingest(job.entries);
  return { ingest, snapshot };
}

// Polls /jobs/<id>/resources/data.json?since=<cursor> while the job runs: every 2 s (the agent's
// push interval) while the page has focus, every 15 s while it does not (blurred window or hidden tab), with one read right
// away when focus comes back. onEntries(entries) for every batch, onDone() once the job finished,
// onWaiting() while there is no data yet. A response with more: true is read on at once. Errors back off 2, 4, 8 then every 10 s (never faster
// than the unfocused interval while unfocused); a success resets it.
export function Poller({ jobId, cursor = null, more = false, intervalMs = 2000, idleMs = 15000, onEntries, onDone, onWaiting, fetchImpl, doc, win }) {
  const d = doc || document;
  const w = win || window;
  const get = fetchImpl || ((url, opts) => w.fetch(url, opts));
  let timer = null;
  let stopped = false;
  let inflight = false;
  let failures = 0;

  const url = () =>
    `/jobs/${encodeURIComponent(jobId)}/resources/data.json` + (cursor ? `?since=${encodeURIComponent(cursor)}` : "");

  const focused = () => !d.hidden && (typeof d.hasFocus === "function" ? d.hasFocus() : true);

  function delay() {
    const base = focused() ? intervalMs : idleMs;
    if (!failures) return base;
    const backoff = Math.min(10000, intervalMs * 2 ** (failures - 1));
    return focused() ? backoff : Math.max(backoff, idleMs);
  }

  function schedule() {
    clearTimeout(timer);
    timer = null;
    if (stopped) return;
    timer = setTimeout(tick, delay());
  }

  function handle(body) {
    failures = 0;
    if (body.mode === "delta" || body.mode === "live") {
      if (body.cursor) cursor = body.cursor;
      if (body.entries && body.entries.length && onEntries) onEntries(body.entries);
      if (!body.running) return finish();
      // the service had more ready than one page: read on right away
      if (body.more && body.cursor) return now();
    } else if (body.mode === "analysis") {
      return finish();
    } else if (body.mode === "none") {
      if (!body.running) return finish();
      if (onWaiting) onWaiting();
    }
    schedule();
  }

  function now() {
    clearTimeout(timer);
    timer = setTimeout(tick, 0);
  }

  function finish() {
    stop();
    if (onDone) onDone();
  }

  function tick() {
    timer = null;
    if (stopped || inflight) return;
    inflight = true;
    get(url(), { credentials: "same-origin" })
      .then((r) => (r && r.ok ? r.json() : Promise.reject(new Error("status " + (r && r.status)))))
      .then((body) => {
        inflight = false;
        if (!stopped) handle(body || {});
      })
      .catch(() => {
        inflight = false;
        if (stopped) return;
        failures += 1;
        schedule();
      });
  }

  // Focus back: read right away. Focus lost: the pending read moves to the slower interval.
  function onFocusChange() {
    if (stopped || inflight) return;
    if (focused() && !failures) {
      clearTimeout(timer);
      tick();
    } else {
      schedule();
    }
  }

  function start() {
    w.addEventListener("focus", onFocusChange);
    w.addEventListener("blur", onFocusChange);
    d.addEventListener("visibilitychange", onFocusChange);
    // the first page said more is ready: catch up right away
    if (more && cursor) now();
    else schedule();
    return api;
  }

  function stop() {
    stopped = true;
    clearTimeout(timer);
    timer = null;
    w.removeEventListener("focus", onFocusChange);
    w.removeEventListener("blur", onFocusChange);
    d.removeEventListener("visibilitychange", onFocusChange);
  }

  const api = { start, stop, cursor: () => cursor, stopped: () => stopped };
  return api;
}
