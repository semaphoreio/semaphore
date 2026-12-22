// Job page "Resources" tab.
// mode "analysis": per-command analysis computed by front (server side) from the job's metrics.
// mode "live": a running job; the page appends new entries from /jobs/<id>/resources/data.json?since=
// (see live.js) and switches to the analysis once the job finished.
// Layout: flamechart of commands (top) -> overview strip with brush + range presets -> one uPlot chart per
// sampled resource (shared x axis, synced cursor) -> command table -> callouts / downloads.

import uPlot from "uplot";
import { LiveModel, Poller } from "./live";

const C = {
  cpu: "#3a7bd5", mem: "#8e44ad", memTot: "#bbb",
  read: "#e67e22", write: "#2c3e50", rx: "#16a085", tx: "#d35400",
};
const DOMINANT = { cpu: ["CPU", "#3a7bd5"], network: ["network", "#16a085"], disk: ["disk", "#e67e22"], idle: ["idle / waiting", "#bdc3c7"] };
const BOUND = {
  cpu: ["CPU-bound", "bg-washed-blue dark-blue"], network: ["network", "bg-washed-green dark-green"],
  disk: ["disk I/O", "bg-washed-yellow dark-gray"], waiting: ["waiting", "bg-light-gray dark-gray"],
  mixed: ["mixed", "bg-near-white gray"], short: ["short", "bg-near-white gray"],
};

const esc = (s) => String(s == null ? "" : s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const bytes = (b) => (b == null ? "-" : b >= 1e9 ? (b / 1e9).toFixed(2) + " GB" : b >= 1e6 ? (b / 1e6).toFixed(1) + " MB" : b >= 1e3 ? (b / 1e3).toFixed(0) + " kB" : Math.round(b) + " B");
const rate = (b) => (b == null ? "-" : bytes(Math.abs(b)) + "/s");
const num = (n) => (n == null ? "-" : n >= 1e6 ? (n / 1e6).toFixed(1) + "M" : n >= 1e3 ? (n / 1e3).toFixed(1) + "k" : String(Math.round(n)));
const gib = (b) => (b == null ? "-" : (b / 2 ** 30).toFixed(2) + " GiB");
const secs = (s) => (s == null ? "-" : s >= 90 ? Math.floor(s / 60) + "m " + Math.round(s % 60) + "s" : s.toFixed(s < 10 ? 1 : 0) + " s");
const pct = (x) => (x == null ? "-" : Math.round(x) + " %");

function el(tag, cls, html) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (html != null) e.innerHTML = html;
  return e;
}
function card(title, body, cls = "") {
  const c = el("div", `bg-white shadow-1 br3 pa3 ${cls}`);
  c.innerHTML = `<div class="f6 b mb2">${title}</div>`;
  if (typeof body === "string") c.insertAdjacentHTML("beforeend", body);
  else if (body) c.appendChild(body);
  return c;
}
function stat(label, value, sub) {
  return `<div class="mr4 mb2"><div class="f7 gray">${label}</div><div class="f4 b">${value}</div>${sub ? `<div class="f7 gray">${sub}</div>` : ""}</div>`;
}

const STYLE = `
.jrm-res .uplot{font-family:inherit;line-height:1.2}
.jrm-res .u-wrap{position:relative;user-select:none}
.jrm-res .u-over,.jrm-res .u-under{position:absolute}
.jrm-res .u-under{overflow:hidden}
.jrm-res .uplot canvas{display:block;position:relative;width:100%;height:100%}
.jrm-res .u-axis{position:absolute}
.jrm-res .u-legend{font-size:12px;margin:0 0 2px 0;text-align:left}
.jrm-res .u-legend .u-marker{width:10px;height:3px;display:inline-block;margin-right:4px;vertical-align:middle}
.jrm-res .u-legend tr{display:inline-block;margin-right:12px;cursor:pointer}
.jrm-res .u-legend th{font-weight:600;padding-right:3px}
.jrm-res .u-legend td{color:#333}
.jrm-res .u-legend .u-off>*{opacity:.35}
.jrm-res .u-select{background:rgba(58,123,213,.12);position:absolute;pointer-events:none}
.jrm-res .u-cursor-x,.jrm-res .u-cursor-y{position:absolute;left:0;top:0;pointer-events:none;will-change:transform}
.jrm-res .u-cursor-x{height:100%;border-right:1px dashed #607d8b}
.jrm-res .u-cursor-y{width:100%;border-bottom:1px dashed #607d8b}
.jrm-res .u-cursor-pt{position:absolute;top:0;left:0;border-radius:50%;border:0 solid;pointer-events:none;will-change:transform}
.jrm-res .u-hz .u-cursor-x{border-right:1px dashed #607d8b}
.jrm-res .flame-bar{position:absolute;top:0;height:100%;border-right:1px solid #fff;overflow:hidden;white-space:nowrap;font-size:11px;color:#fff;padding:3px 4px;box-sizing:border-box;cursor:pointer}
.jrm-res .flame-bar:hover{filter:brightness(1.1);outline:2px solid #333;z-index:2}
.jrm-res .range-btn{font-size:12px;padding:2px 8px;border-radius:3px;border:1px solid #ccc;background:#fff;cursor:pointer;margin:0 4px 4px 0}
.jrm-res .range-btn.on{background:#2c3e50;color:#fff;border-color:#2c3e50}
.jrm-tip{position:fixed;z-index:1100;pointer-events:none;background:#2c3e50;color:#fff;font-size:12px;padding:8px 10px;border-radius:4px;max-width:420px;box-shadow:0 2px 8px rgba(0,0,0,.25)}
`;

// ---------------------------------------------------------------- shared tooltip

let tipEl = null;
let onResize = null;
function tip(html, ev) {
  if (!tipEl || !document.body.contains(tipEl)) { tipEl = el("div", "jrm-tip dn"); document.body.appendChild(tipEl); }
  if (!html) return tipEl.classList.add("dn");
  tipEl.innerHTML = html;
  tipEl.classList.remove("dn");
  const x = Math.min(ev.clientX + 14, window.innerWidth - 440);
  tipEl.style.left = x + "px";
  tipEl.style.top = ev.clientY + 14 + "px";
}

function cmdRollup(c) {
  const io = (a, b) => `${bytes(a)} / ${bytes(b)}`;
  return `<div class="b mb1">${c.idx}. ${esc(c.text)}</div>
    <div>${secs(c.dur_ms / 1000)} · start +${secs(c.start_s)}${c.exit ? ` · <span class="light-red">exit ${esc(c.exit)}</span>` : ""}</div>
    <div>CPU avg ${pct(c.cpu_avg)} · p95 ${pct(c.cpu_p95)} · ${Math.round(c.core_s)} core-s</div>
    <div>Memory peak ${gib(c.mem_max)}</div>
    <div>Disk read / write ${io(c.dr, c.dw)}${c.dro != null ? ` · ops ${num(c.dro)} / ${num(c.dwo)}` : ""}</div>
    <div>Network in / out ${io(c.rx, c.tx)}${c.rxp != null ? ` · pkts ${num(c.rxp)} / ${num(c.txp)}` : ""}</div>
    ${c.hist ? `<div>History p50 ${secs(c.hist.p50_ms / 1000)} (${c.delta_pct > 0 ? "+" : ""}${c.delta_pct} %, ${c.hist.runs} runs)</div>` : ""}`;
}

// ---------------------------------------------------------------- flamechart

function Flamechart(root, { commands, duration, onPick }) {
  const wrap = el("div", "relative");
  const colorMode = el("div", "f7 gray mb2");
  colorMode.innerHTML = `Color by <button class="range-btn on" data-mode="dominant">dominant resource</button><button class="range-btn" data-mode="heat">CPU heat</button>
    <span class="ml2">${Object.values(DOMINANT).map(([n, c]) => `<span class="dib mr2"><span class="dib v-mid mr1" style="width:10px;height:10px;background:${c}"></span>${n}</span>`).join("")}</span>`;
  root.appendChild(colorMode);
  const jobRow = el("div", "relative br2 mb1", "");
  jobRow.style.height = "18px";
  jobRow.style.background = "#34495e";
  jobRow.innerHTML = `<div class="flame-bar" style="left:0;width:100%;background:#34495e">job · ${secs(duration)}</div>`;
  const row = el("div", "relative");
  row.style.height = "30px";
  wrap.appendChild(jobRow);
  wrap.appendChild(row);
  const sel = el("div", "absolute top-0 bottom-0");
  sel.style.cssText += "background:rgba(255,200,0,.25);border:1px solid #f1c40f;pointer-events:none;display:none";
  wrap.appendChild(sel);
  root.appendChild(wrap);
  let mode = "dominant";

  function heat(cpu) {
    const v = Math.max(0, Math.min(1, (cpu || 0) / 100));
    return `hsl(${Math.round(220 - 220 * v)}, 70%, ${Math.round(55 - 10 * v)}%)`;
  }
  function draw() {
    row.replaceChildren(
      ...commands.map((c) => {
        const b = el("div", "flame-bar");
        b.style.left = (c.start_s / duration) * 100 + "%";
        b.style.width = Math.max(0.15, (c.dur_ms / 1000 / duration) * 100) + "%";
        b.style.background = c.exit ? "#e74c3c" : mode === "heat" ? heat(c.cpu_avg) : (DOMINANT[c.dominant] || DOMINANT.idle)[1];
        b.textContent = `${c.idx}. ${c.text}`;
        b.addEventListener("mousemove", (ev) => tip(cmdRollup(c), ev));
        b.addEventListener("mouseleave", () => tip(null));
        b.addEventListener("click", () => onPick(c));
        return b;
      })
    );
  }
  colorMode.querySelectorAll("button").forEach((btn) =>
    btn.addEventListener("click", () => {
      mode = btn.dataset.mode;
      colorMode.querySelectorAll("button").forEach((x) => x.classList.toggle("on", x === btn));
      draw();
    })
  );
  draw();
  return {
    showRange(min, max) {
      if (min <= 0.001 && max >= duration - 0.001) return (sel.style.display = "none");
      sel.style.display = "block";
      sel.style.left = (min / duration) * 100 + "%";
      sel.style.width = ((max - min) / duration) * 100 + "%";
    },
    update(next) {
      commands = next.commands;
      duration = next.duration;
      jobRow.firstChild.textContent = `job · ${secs(duration)}`;
      draw();
    },
  };
}

// ---------------------------------------------------------------- resource charts

// one entry per chart: series built from the columns present in the data
function chartDefs(s) {
  const has = (k) => Array.isArray(s[k]) && s[k].some((v) => v != null);
  const neg = (k) => s[k].map((v) => (v == null ? null : -v));
  const defs = [];
  if (has("cpu")) defs.push({ key: "cpu", title: "CPU", unit: "%", fmt: (v) => (v == null ? "-" : Math.abs(v).toFixed(1) + " %"), range: [0, 100],
    series: [{ label: "busy", data: s.cpu, stroke: C.cpu, fill: C.cpu + "22" }] });
  if (has("mem")) defs.push({ key: "mem", title: "Memory used", fmt: (v) => gib(v), series: [{ label: "used", data: s.mem, stroke: C.mem, fill: C.mem + "22" }], memTotal: true });
  if (has("dr") || has("dw")) defs.push({ key: "disk", title: "Disk throughput · read ↑ / write ↓", fmt: rate, mirrored: true,
    series: [{ label: "read", data: s.dr, stroke: C.read, fill: C.read + "33" }, { label: "write", data: neg("dw"), stroke: C.write, fill: C.write + "33" }] });
  if (has("dro") || has("dwo")) defs.push({ key: "iops", title: "Disk ops · read ↑ / write ↓", fmt: (v) => (v == null ? "-" : num(Math.abs(v)) + " ops/s"), mirrored: true,
    series: [{ label: "read ops", data: s.dro, stroke: C.read }, { label: "write ops", data: neg("dwo"), stroke: C.write }] });
  if (has("rx") || has("tx")) defs.push({ key: "net", title: "Network throughput · receive ↑ / transmit ↓", fmt: rate, mirrored: true,
    series: [{ label: "receive", data: s.rx, stroke: C.rx, fill: C.rx + "33" }, { label: "transmit", data: neg("tx"), stroke: C.tx, fill: C.tx + "33" }] });
  if (has("rxp") || has("txp")) defs.push({ key: "pkts", title: "Network packets · receive ↑ / transmit ↓", fmt: (v) => (v == null ? "-" : num(Math.abs(v)) + " pkt/s"), mirrored: true,
    series: [{ label: "rx packets", data: s.rxp, stroke: C.rx }, { label: "tx packets", data: neg("txp"), stroke: C.tx }] });
  return defs;
}

function bandsPlugin(getCommands, getHighlight) {
  return {
    hooks: {
      drawClear: (u) => {
        const ctx = u.ctx;
        const { top, height } = u.bbox;
        ctx.save();
        getCommands().forEach((c, i) => {
          const x0 = u.valToPos(c.start_s, "x", true);
          const x1 = u.valToPos(c.start_s + c.dur_ms / 1000, "x", true);
          ctx.fillStyle = getHighlight() === c.idx ? "rgba(241,196,15,.22)" : i % 2 ? "rgba(0,0,0,.035)" : "rgba(0,0,0,0)";
          ctx.fillRect(x0, top, Math.max(1, x1 - x0), height);
        });
        ctx.restore();
      },
    },
  };
}

function Charts(root, { series, commands, duration, memTotal, onRange }) {
  const sync = uPlot.sync("jrm-" + Math.random().toString(36).slice(2));
  let highlight = null;
  const charts = [];
  const width = () => Math.max(320, root.clientWidth - 8);

  const cmdAt = (t) => commands.find((c) => t >= c.start_s && t < c.start_s + c.dur_ms / 1000);
  const tooltipPlugin = {
    hooks: {
      setCursor: (u) => {
        const i = u.cursor.idx;
        const ev = u.cursor.event;
        if (i == null || u.cursor.left < 0) return tip(null);
        const t = u.data[0][i];
        const c = cmdAt(t);
        if (c && ev) tip(`<div class="f7 o-80 mb1">+${secs(t)}</div>` + cmdRollup(c), ev);
      },
    },
  };

  const defs = chartDefs(series);
  defs.forEach((d) => {
    const box = card(d.title, el("div"), "mb2");
    root.appendChild(box);
    const yAxis = { stroke: "#888", grid: { stroke: "#eee" }, size: 70, values: (u, vals) => vals.map((v) => d.fmt(v)) };
    const seriesOpts = [{ label: "time", value: (u, v) => (v == null ? "-" : "+" + secs(v)) }].concat(
      d.series.map((s) => ({ label: s.label, stroke: s.stroke, fill: s.fill, width: 1.4, points: { show: false }, value: (u, v) => d.fmt(v), spanGaps: false }))
    );
    const data = [series.t].concat(d.series.map((s) => s.data));
    if (d.memTotal && memTotal) {
      seriesOpts.push({ label: "machine total", stroke: C.memTot, dash: [4, 4], width: 1, points: { show: false }, value: (u, v) => gib(v) });
      data.push(series.t.map(() => memTotal));
    }
    const opts = {
      width: width(), height: 150,
      cursor: { sync: { key: sync.key, setSeries: false }, drag: { x: true, y: false, setScale: false } },
      select: { show: true },
      scales: { x: { time: false, min: 0, max: duration }, y: d.range ? { range: d.range } : d.mirrored ? { range: (u, min, max) => { const m = Math.max(Math.abs(min), Math.abs(max), 1); return [-m * 1.05, m * 1.05]; } } : { range: (u, min, max) => [0, Math.max(max, 1) * 1.08] } },
      axes: [{ stroke: "#888", grid: { stroke: "#f2f2f2" }, values: (u, vals) => vals.map((v) => secs(v)) }, yAxis],
      series: seriesOpts,
      legend: { live: true },
      plugins: [bandsPlugin(() => commands, () => highlight), tooltipPlugin],
      hooks: {
        setSelect: [(u) => {
          if (u.select.width < 4) return;
          const min = u.posToVal(u.select.left, "x"), max = u.posToVal(u.select.left + u.select.width, "x");
          u.setSelect({ left: 0, width: 0 }, false);
          onRange(min, max);
        }],
      },
    };
    const u = new uPlot(opts, data, box.lastChild);
    u.over.addEventListener("mouseleave", () => tip(null));
    charts.push(u);
  });
  if (onResize) window.removeEventListener("resize", onResize);
  onResize = () => charts.forEach((u) => u.setSize({ width: width(), height: 150 }));
  window.addEventListener("resize", onResize);

  return {
    setRange(min, max) {
      charts.forEach((u) => u.setScale("x", { min, max }));
    },
    setHighlight(idx) {
      highlight = idx;
      charts.forEach((u) => u.redraw(false));
    },
    setData(next) {
      series = next.series;
      commands = next.commands;
      const d2 = chartDefs(series);
      charts.forEach((u, i) => {
        const d = d2[i];
        if (!d) return;
        const data = [series.t].concat(d.series.map((s) => s.data));
        if (d.memTotal && memTotal) data.push(series.t.map(() => memTotal));
        u.setData(data, false);
        u.setScale("x", { min: 0, max: next.duration });
      });
    },
    count: () => charts.length,
  };
}

function Overview(root, { series, duration, onRange }) {
  const box = el("div", "mb2");
  root.appendChild(box);
  const w = () => Math.max(320, root.clientWidth - 8);
  const net = series.t.map((_, i) => (series.rx ? series.rx[i] || 0 : 0) + (series.tx ? series.tx[i] || 0 : 0));
  const netMax = Math.max(...net, 1);
  const u = new uPlot(
    {
      width: w(), height: 70, legend: { show: false },
      cursor: { drag: { x: true, y: false, setScale: false }, points: { show: false } },
      scales: { x: { time: false, min: 0, max: duration }, y: { range: [0, 100] } },
      axes: [{ stroke: "#aaa", size: 22, values: (u, vals) => vals.map((v) => secs(v)) }, { show: false }],
      series: [{}, { stroke: C.cpu, fill: C.cpu + "22", width: 1 }, { stroke: C.rx, width: 1 }],
      hooks: {
        setSelect: [(u) => {
          if (u.select.width < 4) return;
          onRange(u.posToVal(u.select.left, "x"), u.posToVal(u.select.left + u.select.width, "x"), true);
        }],
      },
    },
    [series.t, series.cpu || series.t.map(() => 0), net.map((v) => (v / netMax) * 100)],
    box
  );
  return {
    show(min, max) {
      if (min <= 0.001 && max >= duration - 0.001) return u.setSelect({ left: 0, width: 0, top: 0, height: 0 }, false);
      const l = u.valToPos(min, "x"), r = u.valToPos(max, "x");
      u.setSelect({ left: l, width: r - l, top: 0, height: u.bbox.height / devicePixelRatio }, false);
    },
  };
}

// ---------------------------------------------------------------- analysis view

function verdictCard(v) {
  const tone = { up: ["Larger machine", "bg-washed-red dark-red"], down: ["Smaller machine", "bg-washed-green dark-green"], ok: ["Sized right", "bg-washed-blue dark-blue"], unknown: ["Not enough data", "bg-light-gray gray"] }[v.action] || ["", ""];
  return card("Machine size",
    `<span class="f6 ph2 pv1 br2 ${tone[1]}">${tone[0]}${v.target ? ": " + esc(v.target) : ""}</span>
     <p class="f6 mt2 mb0">${esc(v.reason)}</p>
     <div class="f7 gray mt2">Basis: ${esc(v.basis)}.</div>`,
    "w-100 w-third-l mr3-l mb3");
}

function commandTable(a, onPick) {
  const has = (k) => a.commands.some((c) => c[k] != null);
  const tbl = el("table", "w-100 f6 collapse");
  tbl.innerHTML = `<thead><tr class="tl gray f7 bb b--black-10">
    <th class="pv2 pr2">#</th><th class="pr2">Command</th><th class="pr2">Profile</th><th class="pr2 tr">Duration</th><th class="pr2">vs history</th>
    <th class="pr2 tr">CPU avg</th><th class="pr2 tr">Mem peak</th><th class="pr2 tr">Disk read</th><th class="pr2 tr">Disk write</th>
    ${has("dro") ? '<th class="pr2 tr">Read ops</th><th class="pr2 tr">Write ops</th>' : ""}
    <th class="pr2 tr">Net in</th><th class="pr2 tr">Net out</th>${has("rxp") ? '<th class="pr2 tr">Pkts in</th><th class="pr2 tr">Pkts out</th>' : ""}
    <th class="tr">Idle</th></tr></thead>`;
  const tb = el("tbody");
  a.commands.forEach((c) => {
    const tr = el("tr", "bb b--black-05 pointer hover-bg-near-white");
    tr.dataset.cmdRow = c.idx;
    const [bl, bcls] = BOUND[c.bound] || [c.bound, ""];
    let vs = '<span class="gray f7">-</span>';
    if (c.hist) {
      const badge = c.flag === "regression" ? '<span class="ml1 f7 ph1 br1 bg-washed-red dark-red b">regression</span>' : c.flag === "faster" ? '<span class="ml1 f7 ph1 br1 bg-washed-green dark-green">faster</span>' : "";
      vs = `<span class="f7">p50 ${secs(c.hist.p50_ms / 1000)} <span class="${c.delta_pct > 25 ? "dark-red" : c.delta_pct < -25 ? "green" : "gray"}">${c.delta_pct > 0 ? "+" : ""}${c.delta_pct} %</span></span>${badge}`;
    }
    tr.innerHTML = `<td class="pv2 pr2 gray">${c.idx}</td>
      <td class="pr2 code f7" style="max-width:320px"><div class="truncate" title="${esc(c.text)}">${esc(c.text)}</div>${c.exit ? `<span class="f7 red">exit ${esc(c.exit)}</span>` : ""}${c.repeated_download ? `<span class="f7 ph1 br1 bg-washed-yellow">same ${bytes(c.rx)} every run → cache it</span>` : ""}</td>
      <td class="pr2"><span class="f7 ph1 br1 ${bcls}">${bl}</span></td>
      <td class="pr2 tr b">${secs(c.dur_ms / 1000)}</td><td class="pr2">${vs}</td>
      <td class="pr2 tr">${pct(c.cpu_avg)}</td><td class="pr2 tr">${gib(c.mem_max)}</td>
      <td class="pr2 tr">${bytes(c.dr)}</td><td class="pr2 tr">${bytes(c.dw)}</td>
      ${has("dro") ? `<td class="pr2 tr">${num(c.dro)}</td><td class="pr2 tr">${num(c.dwo)}</td>` : ""}
      <td class="pr2 tr">${bytes(c.rx)}</td><td class="pr2 tr">${bytes(c.tx)}</td>
      ${has("rxp") ? `<td class="pr2 tr">${num(c.rxp)}</td><td class="pr2 tr">${num(c.txp)}</td>` : ""}
      <td class="tr">${c.idle_s ? secs(c.idle_s) : "-"}</td>`;
    tr.addEventListener("click", () => onPick(c));
    tb.appendChild(tr);
  });
  tbl.appendChild(tb);
  return tbl;
}

function renderAnalysis(root, d) {
  const a = d.analysis, j = a.job;
  if (a.truncated) root.appendChild(el("div", "bg-washed-yellow pa2 br2 f6 mb3", "Only part of this job's data could be loaded. Totals may be incomplete."));
  const top = el("div", "flex-l items-stretch");
  top.appendChild(verdictCard(a.verdict));
  const hist = a.history && a.history.available
    ? `vs p50 ${secs(a.history.dur_p50_s)} over ${a.history.runs} runs: <span class="${a.history.delta_pct > 10 ? "dark-red b" : a.history.delta_pct < -10 ? "green b" : ""}">${a.history.delta_pct > 0 ? "+" : ""}${a.history.delta_pct} %</span>`
    : "no history yet";
  top.appendChild(card(
    `This job <span class="normal gray">· ${esc(j.machine_type)} · ${j.ncpu} vCPU · ${gib(j.mem_total)}${j.running ? ' · <span class="dark-blue">running</span>' : j.partial ? ' · <span class="dark-red">incomplete data</span>' : ""}</span>`,
    `<div class="flex flex-wrap">${stat("Duration", secs(j.duration_s), hist)}${stat("CPU p50 / p95", pct(j.cpu_p50) + " / " + pct(j.cpu_p95), Math.round(j.core_s) + " core-seconds")}${stat("Memory peak", gib(j.mem_max), pct(j.mem_ratio * 100) + " of the machine")}${stat("Disk read / write", bytes(j.dr) + " / " + bytes(j.dw))}${stat("Network in / out", bytes(j.rx) + " / " + bytes(j.tx))}${stat("Idle", secs(j.idle_s), "CPU < 5 % and no I/O")}</div>`,
    "flex-auto mb3"));
  root.appendChild(top);

  // flamechart + range controls + charts
  const flameCard = card("Commands <span class='normal gray f7'>· hover for the rollup, click to zoom every chart to the command</span>", el("div"), "mb2");
  root.appendChild(flameCard);
  const rangeCard = card("Time range <span class='normal gray f7'>· drag on the strip or on any chart to zoom</span>", el("div"), "mb2");
  const presets = el("div", "mb1");
  rangeCard.lastChild.appendChild(presets);
  const stripBox = el("div");
  rangeCard.lastChild.appendChild(stripBox);
  root.appendChild(rangeCard);
  const chartsBox = el("div");
  root.appendChild(chartsBox);

  let current = null;
  const setRange = (min, max, label) => {
    min = Math.max(0, min); max = Math.min(j.duration_s, max);
    if (max - min < 0.5) max = min + 0.5;
    charts.setRange(min, max);
    flame.showRange(min, max);
    strip.show(min, max);
    current = label || null;
    presets.querySelectorAll("button").forEach((b) => b.classList.toggle("on", b.dataset.label === (current || "")));
    presets.querySelector(".range-label").textContent = `${secs(min)} → ${secs(max)} (${secs(max - min)})`;
  };
  const pick = (c) => {
    const pad = Math.max(1, c.dur_ms / 1000 * 0.05);
    charts.setHighlight(c.idx);
    document.querySelectorAll("[data-cmd-row]").forEach((r) => r.classList.toggle("bg-washed-yellow", Number(r.dataset.cmdRow) === c.idx));
    setRange(c.start_s - pad, c.start_s + c.dur_ms / 1000 + pad, "cmd-" + c.idx);
  };
  presets.innerHTML = `<button class="range-btn on" data-label="">Whole job</button>` +
    a.commands.filter((c) => c.dur_ms >= 2000).map((c) => `<button class="range-btn" data-label="cmd-${c.idx}" title="${esc(c.text)}">${c.idx}. ${esc(c.text.slice(0, 24))}</button>`).join("") +
    `<span class="range-label f7 gray ml2"></span>`;
  presets.addEventListener("click", (ev) => {
    const b = ev.target.closest("button");
    if (!b) return;
    if (!b.dataset.label) { charts.setHighlight(null); return setRange(0, j.duration_s, null); }
    pick(a.commands.find((c) => "cmd-" + c.idx === b.dataset.label));
  });

  const flame = Flamechart(flameCard.lastChild, { commands: a.commands, duration: j.duration_s, onPick: pick });
  const strip = Overview(stripBox, { series: a.series, duration: j.duration_s, onRange: (min, max) => setRange(min, max) });
  const charts = Charts(chartsBox, { series: a.series, commands: a.commands, duration: j.duration_s, memTotal: j.mem_total, onRange: (min, max) => setRange(min, max) });
  setRange(0, j.duration_s, null);

  root.appendChild(card("Command rollups <span class='normal gray f7'>· totals per direction; click a row to zoom</span>", commandTable(a, pick), "mt3 mb3 overflow-x-auto"));

  // callouts, downloads
  if (a.callouts.length) {
    root.appendChild(card("Callouts", a.callouts.map((c) => `<div class="mb1 f6"><span class="gray">${esc(c.label)}:</span> <span class="code f7">${c.idx}. ${esc(c.text)}</span> · ${esc(c.detail)}</div>`).join(""), "mb3"));
  }
  const dl = a.downloads.length
    ? a.downloads.map((x) => `<div class="mb2"><span class="code f7">${x.idx}. ${esc(x.text)}</span><br><span class="f6 b">${bytes(x.bytes)}</span>
        ${x.repeated ? `<span class="f7 ph1 br1 bg-washed-yellow dark-gray ml1">same amount on ${x.runs} previous runs: cache it</span>` : ""}</div>`).join("")
    : '<p class="f6 gray mb0">No command downloaded more than 50 MB.</p>';
  root.appendChild(card("Downloads", dl, "mb3"));
}

function message(root, text) {
  root.appendChild(card("Resources", `<p class="f6 mb0">${text}</p>`, "mb3"));
}

const MESSAGES = {
  none: "No resource metrics for this job.",
  waiting: "No resource metrics yet. This page updates while the job runs.",
  unavailable: "Resource metrics are unavailable right now. Try again later.",
};

// ---------------------------------------------------------------- live view

function LiveView(root, job) {
  const model = LiveModel(job);
  root.replaceChildren();
  const head = card("Live resources <span class='normal f7 gray'>· updates while the job runs</span>", el("div", "flex flex-wrap items-end"), "mb2");
  const flameCard = card("Commands", el("div"), "mb2");
  const chartsBox = el("div");
  root.append(head, flameCard, chartsBox);
  let flame = null, charts = null;

  function paint() {
    const s = model.snapshot();
    if (!s.samples) {
      head.lastChild.innerHTML = `<p class="f6 gray mb0">${MESSAGES.waiting}</p>`;
      return;
    }
    if (!flame) flame = Flamechart(flameCard.lastChild, { commands: s.commands, duration: s.duration, onPick: () => {} });
    else flame.update({ commands: s.commands, duration: s.duration });
    if (!charts) charts = Charts(chartsBox, { series: s.series, commands: s.commands, duration: s.duration, memTotal: s.memTotal, onRange: (a, b) => charts.setRange(a, b) });
    else charts.setData({ series: s.series, commands: s.commands, duration: s.duration });
    const l = s.latest;
    head.lastChild.innerHTML = stat("Elapsed", secs(s.now)) +
      stat("Now running", s.current ? `<span class="code f6">${s.current.idx}. ${esc(s.current.text)}</span>` : "-") +
      stat("CPU", pct(l.cpu)) + stat("Memory", gib(l.mem)) +
      stat("Disk r / w", rate(l.dr) + " / " + rate(l.dw)) + stat("Net in / out", rate(l.rx) + " / " + rate(l.tx));
  }

  paint();
  return { append(entries) { model.ingest(entries); paint(); } };
}

function render(root, data) {
  root.replaceChildren();
  tip(null);
  if (data.mode === "analysis") return renderAnalysis(root, data);
  message(root, data.mode === "none" && data.running ? MESSAGES.waiting : MESSAGES[data.mode] || MESSAGES.unavailable);
}

let poller = null;

function stopPoller() {
  if (poller) poller.stop();
  poller = null;
}

// A running job: render what is there, then append new entries until the job finished.
function follow(root, data) {
  stopPoller();
  let view = data.mode === "live" ? LiveView(root, { ...(data.job || {}), entries: data.entries }) : null;
  poller = Poller({
    jobId: data.job_id,
    cursor: data.mode === "live" ? data.cursor : null,
    more: data.mode === "live" && data.more === true,
    onEntries: (entries) => {
      if (!view) view = LiveView(root, data.job || {});
      view.append(entries);
    },
    onDone: () => {
      window
        .fetch(`/jobs/${encodeURIComponent(data.job_id)}/resources/data.json`, { credentials: "same-origin" })
        .then((r) => (r.ok ? r.json() : { mode: "unavailable" }))
        .catch(() => ({ mode: "unavailable" }))
        .then((next) => render(root, next));
    },
  }).start();
  window.addEventListener("pagehide", stopPoller);
}

export const JobResources = {
  init(root, data) {
    JobResources.stop();
    if (!root || !data) return;
    root.classList.add("jrm-res");
    if (!document.getElementById("jrm-res-style")) {
      const style = document.createElement("style");
      style.id = "jrm-res-style";
      style.textContent = STYLE;
      document.head.appendChild(style);
    }
    if (data.running && (data.mode === "live" || data.mode === "none")) return follow(root, data);
    render(root, data);
  },
  // Releases the page before Turbo swaps it out: the poller and the window listeners.
  stop() {
    stopPoller();
    window.removeEventListener("pagehide", stopPoller);
    if (onResize) window.removeEventListener("resize", onResize);
    onResize = null;
  },
};

// shared with the workflow page side bar (sidebar.js)
export { Flamechart, STYLE, DOMINANT, C as COLORS, el, card, stat, esc, bytes, rate, gib, secs, pct, verdictCard, cmdRollup, tip };
