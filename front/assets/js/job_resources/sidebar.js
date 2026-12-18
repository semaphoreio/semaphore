// Workflow page: a small resources icon on every job box, nothing else. Clicking it opens a side bar
// with a compact version of the job's Resources view and a link to the full page.
// Data: GET /jobs/<id>/resources/summary.json, requested only after the click, for that job only.
// Runs only when the page carries the #job-resource-metrics marker, which the server renders only
// with the feature enabled.

import { Flamechart, STYLE, DOMINANT, COLORS, el, stat, esc, bytes, rate, gib, secs, pct, verdictCard, cmdRollup, tip } from "./job_resources";
import { LiveModel, Poller } from "./live";

const SIDE_STYLE = `
.jrm-job-icon{display:inline-flex;align-items:center;gap:3px;margin-right:6px;padding:1px 4px;border-radius:3px;cursor:pointer;color:#8a9499;line-height:1}
.jrm-job-icon:hover,.jrm-job-icon.on{background:#e8eef7;color:#3a7bd5}
.jrm-job-icon svg{display:block}
.jrm-badge{font-size:10px;padding:0 3px;border-radius:3px;white-space:nowrap}
.jrm-badge.bad{color:#c0392b;background:#fdecea}
.jrm-side{position:fixed;top:0;right:0;bottom:0;width:min(560px,96vw);background:#fff;z-index:1000;box-shadow:-6px 0 24px rgba(0,0,0,.18);
  transform:translateX(105%);transition:transform .18s ease-out;display:flex;flex-direction:column}
.jrm-side.open{transform:translateX(0)}
.jrm-side .jrm-side-body{overflow-y:auto;padding:16px 20px 24px}
.jrm-side .jrm-side-head{display:flex;align-items:center;justify-content:space-between;padding:14px 20px;border-bottom:1px solid #eee}
.jrm-side .jrm-close{cursor:pointer;font-size:22px;line-height:1;color:#888;padding:0 4px}
.jrm-side .jrm-close:hover{color:#222}
.jrm-side .spark-row{display:flex;align-items:center;justify-content:space-between;padding:4px 0;border-bottom:1px solid #f3f3f3;font-size:12px}
`;

const ICON = `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><path d="M1.5 14.5h13"/><path d="M3.5 11.5v-3"/><path d="M6.5 11.5v-7"/><path d="M9.5 11.5v-5"/><path d="M12.5 11.5v-9"/></svg>`;

let sidebar = null;
// Results per job for this page session. Only finished jobs with data are kept:
// a running job, or one without data yet, is fetched again on the next open.
const results = new Map();
let current = null; // job id the side bar is showing, so a late response for another job is dropped

function cacheable(d) {
  return !!(d && d.mode === "ok" && d.summary && d.summary.job && !d.summary.job.running);
}

function loadSummary(jobId) {
  if (results.has(jobId)) return Promise.resolve(results.get(jobId));
  return window
    .fetch(`/jobs/${encodeURIComponent(jobId)}/resources/summary.json`, {
      credentials: "same-origin",
    })
    .then((r) => (r.ok ? r.json() : { mode: "unavailable" }))
    .catch(() => ({ mode: "unavailable" }))
    .then((d) => {
      if (cacheable(d)) results.set(jobId, d);
      return d;
    });
}

function sparkline(values, { width = 220, height = 26, color = "#3a7bd5", max = null, mirror = null } = {}) {
  const NS = "http://www.w3.org/2000/svg";
  const s = document.createElementNS(NS, "svg");
  s.setAttribute("width", width); s.setAttribute("height", height); s.setAttribute("viewBox", `0 0 ${width} ${height}`);
  const draw = (vals, col, up) => {
    const v = vals.map((x) => x || 0);
    if (!v.length) return;
    const m = max || Math.max(...v, ...(mirror ? mirror.map((x) => x || 0) : []), 1e-9);
    const mid = mirror ? height / 2 : height;
    const span = mirror ? height / 2 - 1 : height - 2;
    const pts = v.map((x, i) => [(i / Math.max(1, v.length - 1)) * width, up ? mid - (Math.min(x, m) / m) * span : mid + (Math.min(x, m) / m) * span]);
    const path = document.createElementNS(NS, "path");
    path.setAttribute("d", `M0,${mid} ` + pts.map((p) => `L${p[0].toFixed(1)},${p[1].toFixed(1)}`).join(" ") + ` L${width},${mid} Z`);
    path.setAttribute("fill", col); path.setAttribute("fill-opacity", "0.25"); path.setAttribute("stroke", col); path.setAttribute("stroke-width", "1");
    s.appendChild(path);
  };
  draw(values, color, true);
  if (mirror) draw(mirror, mirror.color || "#2c3e50", false);
  return s;
}

function ensureSidebar() {
  if (sidebar && document.body.contains(sidebar)) return sidebar;
  if (!document.getElementById("jrm-side-style")) {
    const st = document.createElement("style");
    st.id = "jrm-side-style";
    st.textContent = STYLE + SIDE_STYLE;
    document.head.appendChild(st);
  }
  sidebar = el("div", "jrm-side jrm-res");
  sidebar.innerHTML = `<div class="jrm-side-head"><div class="jrm-side-title f4 b truncate"></div><span class="jrm-close" title="Close (Esc)">×</span></div><div class="jrm-side-body"></div>`;
  sidebar.querySelector(".jrm-close").addEventListener("click", closeSidebar);
  document.body.appendChild(sidebar);
  return sidebar;
}
let poller = null;
let observer = null;

function onKeydown(e) {
  if (e.key === "Escape") closeSidebar();
}

function stopPolling() {
  if (poller) poller.stop();
  poller = null;
}

function closeSidebar() {
  stopPolling();
  current = null;
  if (!sidebar) return;
  sidebar.classList.remove("open");
  document.querySelectorAll(".jrm-job-icon.on").forEach((i) => i.classList.remove("on"));
  tip(null);
}

function renderSidebar(d) {
  const sb = ensureSidebar();
  const s = d.summary, j = s.job;
  sb.querySelector(".jrm-side-title").textContent = d.job_name;
  const body = sb.querySelector(".jrm-side-body");
  body.replaceChildren();
  if (s.truncated) body.appendChild(el("div", "bg-washed-yellow pa2 br2 f7 mb3", "Only part of this job's data could be loaded. Totals may be incomplete."));

  const open = el("a", "btn btn-primary db tc mb3", "Open detailed view →");
  open.href = d.detail_url;
  body.appendChild(open);

  // headline numbers
  const hist = s.history && s.history.available
    ? `vs p50 ${secs(s.history.dur_p50_s)} (${s.history.runs} runs): <span class="${s.history.delta_pct > 10 ? "dark-red b" : s.history.delta_pct < -10 ? "green b" : ""}">${s.history.delta_pct > 0 ? "+" : ""}${s.history.delta_pct} %</span>`
    : "no history yet";
  body.appendChild(el("div", "flex flex-wrap mb2",
    stat("Duration", secs(j.duration_s), hist) + stat("CPU p95", pct(j.cpu_p95), `${j.ncpu} vCPU · ${esc(j.machine_type)}`) +
    stat("Memory peak", gib(j.mem_max), pct((j.mem_ratio || 0) * 100) + " of " + gib(j.mem_total))));

  const v = verdictCard(s.verdict);
  v.className = "bg-white ba b--black-10 br3 pa3 mb3";
  body.appendChild(v);

  // mini flamechart
  const flameBox = el("div", "mb3");
  flameBox.appendChild(el("div", "f6 b mb1", "Commands"));
  const fl = el("div");
  flameBox.appendChild(fl);
  body.appendChild(flameBox);
  Flamechart(fl, { commands: s.commands, duration: j.duration_s, onPick: () => { window.location.href = d.detail_url; } });

  // resource sparklines (bucket max)
  const sp = s.spark || {};
  const rows = el("div", "mb3");
  rows.appendChild(el("div", "f6 b mb1", "Resources <span class='normal gray f7'>· peaks over the job</span>"));
  const row = (label, value, svg) => {
    const r = el("div", "spark-row", `<span class="w4">${label}</span><span class="gray w4 tr mr2">${value}</span>`);
    r.appendChild(svg);
    rows.appendChild(r);
  };
  if (sp.cpu) row("CPU", pct(j.cpu_p95) + " p95", sparkline(sp.cpu, { max: 100, color: COLORS.cpu }));
  if (sp.mem) row("Memory", gib(j.mem_max), sparkline(sp.mem, { max: j.mem_total, color: COLORS.mem }));
  if (sp.rx || sp.tx) { const m = Object.assign((sp.tx || []).slice(), { color: COLORS.tx }); row("Network in ↑ / out ↓", `${bytes(j.rx)} / ${bytes(j.tx)}`, sparkline(sp.rx || [], { color: COLORS.rx, mirror: m })); }
  if (sp.dr || sp.dw) { const m = Object.assign((sp.dw || []).slice(), { color: COLORS.write }); row("Disk read ↑ / write ↓", `${bytes(j.dr)} / ${bytes(j.dw)}`, sparkline(sp.dr || [], { color: COLORS.read, mirror: m })); }
  body.appendChild(rows);

  // heaviest commands
  const top = el("div", "mb3");
  top.appendChild(el("div", "f6 b mb1", "Heaviest commands"));
  s.top.forEach((c) => {
    const full = s.commands.find((x) => x.idx === c.idx) || c;
    const r = el("div", "flex items-center justify-between pv1 bb b--black-05 f6");
    const dom = DOMINANT[c.dominant] || DOMINANT.idle;
    r.innerHTML = `<span class="flex items-center truncate mr2"><span class="dib mr2 flex-shrink-0" style="width:8px;height:8px;border-radius:2px;background:${dom[1]}"></span>
      <span class="code f7 truncate" title="${esc(c.text)}">${c.idx}. ${esc(c.text)}</span></span>
      <span class="flex-shrink-0">${c.flag === "regression" ? `<span class="jrm-badge bad mr1">+${c.delta_pct}%</span>` : ""}<b>${secs(c.dur_ms / 1000)}</b> <span class="gray f7">${c.share_pct}%</span></span>`;
    r.addEventListener("mousemove", (ev) => tip(cmdRollup(full), ev));
    r.addEventListener("mouseleave", () => tip(null));
    top.appendChild(r);
  });
  body.appendChild(top);

  // callouts: regressions, downloads
  const notes = [];
  s.regressions.forEach((c) => notes.push(`<span class="dark-red b">Regression</span> <span class="code f7">${c.idx}. ${esc(c.text)}</span> is ${c.delta_pct}% slower than its p50.`));
  s.downloads.forEach((x) => notes.push(x.repeated
    ? `<span class="b">Cache it:</span> <span class="code f7">${x.idx}. ${esc(x.text)}</span> downloads the same ${bytes(x.bytes)} on every run (${x.runs} runs).`
    : `<span class="b">Download:</span> <span class="code f7">${x.idx}. ${esc(x.text)}</span> pulled ${bytes(x.bytes)}.`));
  if (notes.length) {
    const n = el("div", "mb3");
    n.appendChild(el("div", "f6 b mb1", "Callouts"));
    notes.forEach((t) => n.appendChild(el("div", "f6 mb1", t)));
    body.appendChild(n);
  }
  sb.classList.add("open");
}

const STATE_TEXT = {
  loading: "Loading resource metrics…",
  waiting: "No resource metrics yet. This updates while the job runs.",
  none: "No resource metrics for this job.",
  unavailable: "Resource metrics are unavailable right now. Try again later.",
};

function renderState(name, state) {
  const sb = ensureSidebar();
  sb.querySelector(".jrm-side-title").textContent = name || "";
  const body = sb.querySelector(".jrm-side-body");
  body.replaceChildren(el("p", "f6 gray mv3", esc(STATE_TEXT[state] || STATE_TEXT.unavailable)));
  body.dataset.state = state;
  sb.classList.add("open");
}

// Click on a job icon: open the side bar at once in a loading state, then fetch that job only.
// Running job: compact live panel, new entries appended every 2 s until the job
// finished or the side bar closes; then the finished summary is loaded.
function renderLive(jobId, name, d) {
  const sb = ensureSidebar();
  sb.querySelector(".jrm-side-title").textContent = d.job_name || name || "";
  const body = sb.querySelector(".jrm-side-body");
  body.replaceChildren();
  body.dataset.state = "live";
  const open = el("a", "btn btn-primary db tc mb3", "Open detailed view →");
  open.href = d.detail_url;
  const stats = el("div", "flex flex-wrap mb2");
  const flame = el("div", "mb3");
  const spark = el("div", "mb3");
  body.append(open, stats, flame, spark);
  const model = LiveModel({ ...(d.job || {}), entries: d.entries });
  let chart = null;

  const paint = () => {
    const s = model.snapshot();
    const l = s.latest;
    stats.innerHTML = s.samples
      ? stat("Elapsed", secs(s.now)) + stat("Now running", s.current ? `<span class="code f6">${s.current.idx}. ${esc(s.current.text)}</span>` : "-") +
        stat("CPU", pct(l.cpu)) + stat("Memory", gib(l.mem)) + stat("Net in / out", rate(l.rx) + " / " + rate(l.tx))
      : `<p class="f6 gray mv3">${esc(STATE_TEXT.waiting)}</p>`;
    if (!s.commands.length) return;
    if (!chart) chart = Flamechart(flame, { commands: s.commands, duration: s.duration, onPick: () => { window.location.href = d.detail_url; } });
    else chart.update({ commands: s.commands, duration: s.duration });
    spark.replaceChildren(el("div", "f6 b mb1", "CPU"), sparkline(s.series.cpu.slice(-90), { max: 100, color: COLORS.cpu }));
  };

  paint();
  stopPolling();
  poller = Poller({
    jobId,
    cursor: d.mode === "live" ? d.cursor : null,
    more: d.mode === "live" && d.more === true,
    onEntries: (entries) => {
      if (current !== jobId) return;
      model.ingest(entries);
      paint();
    },
    onDone: () => {
      poller = null;
      if (current === jobId) openFor(jobId, name);
    },
  }).start();
}

// Click on a job icon: open the side bar at once in a loading state, then fetch that job only.
function openFor(jobId, name) {
  stopPolling();
  current = jobId;
  renderState(name, "loading");
  return loadSummary(jobId).then((d) => {
    if (current !== jobId || !sidebar || !sidebar.classList.contains("open")) return;
    if (d && d.mode === "ok" && d.summary) {
      renderSidebar(d);
      sidebar.querySelector(".jrm-side-body").dataset.state = "ok";
    } else if (d && (d.mode === "live" || (d.mode === "none" && d.running))) {
      renderLive(jobId, name, d);
    } else {
      renderState(name, d && d.mode === "none" ? "none" : "unavailable");
    }
  });
}

function decorate(link) {
  if (link.dataset.jrmDone) return;
  link.dataset.jrmDone = "1";
  const jobId = link.dataset.jobResourcesId;
  const icon = el("span", "jrm-job-icon", ICON);
  icon.title = "Resources: open summary";
  icon.dataset.jobId = jobId;
  icon.addEventListener("click", (ev) => {
    ev.preventDefault();
    ev.stopPropagation();
    document.querySelectorAll(".jrm-job-icon.on").forEach((i) => i.classList.remove("on"));
    icon.classList.add("on");
    const nameBox = link.firstElementChild || link;
    openFor(jobId, (nameBox.textContent || "").trim());
  });
  // next to the job name, inside the existing slack before the timer (the diagram sizes boxes before we add it)
  const nameBox = link.firstElementChild || link;
  icon.style.marginLeft = "6px";
  nameBox.appendChild(icon);
}

function scan(root) {
  root.querySelectorAll("a[data-job-resources-id]").forEach(decorate);
}

export const JobMetricsSidebar = {
  enabled() {
    const marker = document.getElementById("job-resource-metrics");
    return !!(marker && marker.dataset.enabled === "true");
  },
  init() {
    JobMetricsSidebar.stop();
    if (!JobMetricsSidebar.enabled()) return;
    scan(document);
    document.addEventListener("keydown", onKeydown);
    // the pipeline diagram re-renders on poll: decorate new job boxes as they appear
    observer = new MutationObserver((muts) => {
      for (const m of muts) m.addedNodes.forEach((n) => n.nodeType === 1 && scan(n.matches && n.matches("a") ? n.parentNode || n : n));
    });
    observer.observe(document.body, { childList: true, subtree: true });
  },
  open: openFor,
  // Releases the page before Turbo swaps it out: the poller, the observer and the document listener.
  stop() {
    stopPolling();
    if (observer) observer.disconnect();
    observer = null;
    document.removeEventListener("keydown", onKeydown);
    results.clear();
    current = null;
    if (sidebar) sidebar.remove();
    sidebar = null;
  },
  // tests only
  reset() {
    JobMetricsSidebar.stop();
  },
};
