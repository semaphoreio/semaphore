import { ComponentChildren } from "preact";
import type {} from "../custom_types/time_ago";
import { useEffect, useId, useRef, useState } from "preact/hooks";
import { Block, Job, Pipeline, STATUSES, STATUS_LABEL, Status, blockStatus, blockSummary, countJobs, formatAgo, formatDuration, paramsOf, stopReason } from "./model";
import { focus, hits, now, popover, query, toggleParams } from "./store";
import { PARAM_LINES } from "./layout";
import { JOB_ROW_H, jobRows } from "./lines";

export const StatusIcon = ({ status, size = 16 }: { status: Status, size?: number, }) => {
  const fill = { style: { fill: `var(--wf-map-${status})` } };
  const glyph = { style: { fill: `#fff` } };
  return (
    <svg className="wf-map-icon" width={size} height={size} viewBox="0 0 16 16" role="img" aria-label={STATUS_LABEL[status]}>
      {status === `pending` ? (
        <path {...fill} d="M8 0c4.418 0 8 3.59 8 8 0 4.418-3.59 8-8 8-4.418 0-8-3.59-8-8 0-4.418 3.59-8 8-8zM2 8c0 3.308 2.69 6 6 6 3.308 0 6-2.69 6-6 0-3.308-2.69-6-6-6-3.308 0-6 2.69-6 6z"/>
      ) : (
        <circle {...fill} cx="8" cy="8" r="8"/>
      )}
      {status === `passed` && <path {...glyph} d="M7.456 8.577L6.273 7.45a1 1 0 00-1.38 1.448l1.917 1.826a1 1 0 001.423-.044l3.386-3.652a1 1 0 00-1.466-1.36z"/>}
      {status === `failed` && <path {...glyph} d="M5.293 6.707l4 4a1 1 0 101.414-1.414l-4-4a1 1 0 00-1.414 1.414zM5.293 9.293l4-4a1 1 0 111.414 1.414l-4 4a1 1 0 01-1.414-1.414z"/>}
      {(status === `stopped` || status === `canceled`) && <path {...glyph} d="M5.994 9l4.023.023a1 1 0 00.011-2L6.006 7a1 1 0 00-.012 2z"/>}
      {status === `running` && (
        <g {...glyph}>
          <circle cx="5" cy="8" r="1"/>
          <circle cx="8" cy="8" r="1"/>
          <circle cx="11" cy="8" r="1"/>
        </g>
      )}
      {status === `queued` && (
        <g {...glyph}>
          <rect height="4" rx="1" width="2" x="3" y="5"/>
          <rect height="4" rx="1" width="2" x="7" y="6"/>
          <rect height="4" rx="1" width="2" x="11" y="7"/>
        </g>
      )}
      {status === `skipped` && <path {...glyph} d="M4 5l3.5 3L4 11zm5 0l3.5 3L9 11z"/>}
    </svg>
  );
};

export const Highlight = ({ text }: { text: string, }) => {
  const q = query.value.trim();
  const i = q ? text.toLowerCase().indexOf(q.toLowerCase()) : -1;
  if (i < 0) return <>{text}</>;
  return (
    <>
      {text.slice(0, i)}
      <mark>{text.slice(i, i + q.length)}</mark>
      {text.slice(i + q.length)}
    </>
  );
};

export const DOUBLE_CLICK_MS = 300;
const pending = new WeakMap<Element, number>();
let down = { x: 0, y: 0 };
document.addEventListener(`pointerdown`, (e) => (down = { x: e.clientX, y: e.clientY }), true);

export const plainClick = (e: MouseEvent, act: (el: Element) => void) => {
  const el = e.currentTarget as Element;
  window.clearTimeout(pending.get(el));
  const s = window.getSelection();
  const moved = e.detail > 0 && (Math.abs(e.clientX - down.x) > 3 || Math.abs(e.clientY - down.y) > 3);
  if (e.detail > 1 || moved || (s && !s.isCollapsed && el.contains(s.anchorNode))) return;
  if ((e.target as Element).closest(`.wf-map-name`)) pending.set(el, window.setTimeout(() => act(el), DOUBLE_CLICK_MS));
  else act(el);
};

export const COPIED_MS = 1500;

const CopyName = () => {
  const [copied, setCopied] = useState(false);
  return (
    <span
      role="button"
      className={`wf-map-copy ${copied ? `copied` : ``}`}
      aria-label={copied ? `Copied` : `Copy the name`}
      onPointerDown={(e) => e.stopPropagation()}
      onClick={(e) => {
        e.stopPropagation();
        e.preventDefault();
        void navigator.clipboard.writeText(e.currentTarget.parentElement.textContent).then(() => {
          setCopied(true);
          window.setTimeout(() => setCopied(false), COPIED_MS);
        });
      }}
    >
      <svg viewBox="0 0 16 16" width="12" height="12" aria-hidden="true">
        {copied ? (
          <path d="M13.8 3.7 6 11.5 2.2 7.7l1-1L6 9.4l6.8-6.8z"/>
        ) : (
          <path d="M5 1h8a1 1 0 0 1 1 1v9h-1.5V2.5H5zM3 4h7a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1V5a1 1 0 0 1 1-1zm.5 1.5v8h6v-8z"/>
        )}
      </svg>
    </span>
  );
};

export const Name = ({ className = ``, children }: { className?: string, children: ComponentChildren, }) => (
  <span className={`wf-map-name nopan nodrag ${className}`}>
    <span className="wf-map-name-text">
      {children}
      <CopyName/>
    </span>
  </span>
);

export const Chevron = ({ open }: { open: boolean, }) => (
  <svg className={`wf-map-chevron ${open ? `open` : ``}`} viewBox="0 0 16 16" width="12" height="12" aria-hidden="true">
    <path d="M6 3.5 10.5 8 6 12.5" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"/>
  </svg>
);

export const Duration = ({ start, end, running }: { start: number | null, end: number | null, running: boolean, }) => {
  const seconds = start ? (end ?? (running ? now.value : start)) - start : null;
  return <span className="wf-map-time">{seconds === null ? `--:--` : formatDuration(seconds)}</span>;
};

export const JobRow = ({ job, text = job.name, height }: { job: Job, text?: string, height?: number, }) => {
  const h = hits.value;
  const f = focus.value;
  const flash = f?.kind === `job` && f.id === job.key;
  const cls = [`wf-map-job`, job.status === `failed` ? `failed` : ``, h.active && !h.jobs.has(job) ? `dim` : ``, h.active && h.jobs.has(job) ? `hit` : ``, flash ? `flash` : ``].join(` `);
  const body = (
    <>
      <StatusIcon status={job.status} size={14}/>
      <Name className="wf-map-job-name">
        <Highlight text={text}/>
      </Name>
      {job.reused ? <span className="wf-map-time">reused</span> : <Duration start={job.startedAt} end={job.finishedAt} running={job.status === `running`}/>}
    </>
  );
  const href = job.url ?? (job.id && `/jobs/${job.id}`);
  return href ? (
    <a className={cls} style={{ height }} title={text === job.name ? undefined : job.name} href={href} draggable={false} key={flash ? `${job.key}:${f.seq}` : job.key} onClick={(e) => e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || (e.preventDefault(), plainClick(e, () => window.location.assign(href)))}>
      {body}
    </a>
  ) : (
    <div className={cls} style={{ height }} title={text === job.name ? undefined : job.name} key={job.key}>
      {body}
    </div>
  );
};

export const StatusBar = ({ jobs }: { jobs: Job[], }) => {
  const c = countJobs(jobs);
  const present = STATUSES.filter((s) => c[s]);
  return (
    <span className="wf-map-bar" role="img" aria-label={present.map((s) => `${c[s]} ${STATUS_LABEL[s].toLowerCase()}`).join(`, `)}>
      {present.map((s) => (
        <span key={s} className={`wf-map-bar-${s}`} style={{ flexGrow: c[s], backgroundColor: `var(--wf-map-${s})` }}/>
      ))}
    </span>
  );
};

export const BlockSummary = ({ block, onClick }: { block: Block, onClick: () => void, }) => {
  const f = focus.value;
  return (
    <button className={`wf-map-summary ${blockStatus(block) === `failed` ? `failed` : ``} ${f && (f.id === block.id || f.id.startsWith(`${block.id}#`)) ? `focused` : ``}`} aria-expanded={false} onClick={(e) => plainClick(e, onClick)}>
      <span className="wf-map-summary-name">
        <Chevron open={false}/>
        <StatusIcon status={blockStatus(block)}/>
        <Name className="wf-map-block-name">
          <Highlight text={block.name}/>
        </Name>
      </span>
      <StatusBar jobs={block.jobs}/>
      <span className="wf-map-summary-meta">{blockSummary(block)}</span>
    </button>
  );
};

export const BlockCard = ({ block, onHeaderClick }: { block: Block, onHeaderClick?: () => void, }) => {
  const h = hits.value;
  const f = focus.value;
  const focused = f && (f.id === block.id || f.id.startsWith(`${block.id}#`));
  const st = blockStatus(block);
  return (
    <div className={`wf-map-block ${st === `failed` ? `failed` : ``} ${h.active && !h.blocks.has(block) ? `dim` : ``} ${focused ? `focused` : ``}`}>
      <button className="wf-map-block-head" aria-expanded={true} onClick={(e) => plainClick(e, () => onHeaderClick?.())}>
        <Chevron open/>
        <StatusIcon status={st}/>
        <Name className="wf-map-block-name">
          <Highlight text={block.name}/>
        </Name>
      </button>
      {jobRows(block).rows.map((r) =>
        r.job ? (
          <JobRow key={r.job.key} job={r.job} text={r.text} height={r.h > JOB_ROW_H ? r.h : undefined}/>
        ) : (
          <div key={`group:${r.text}`} className="wf-map-job-group" style={{ height: r.h }} title={r.text}>
            {r.text}
          </div>
        )
      )}
    </div>
  );
};

export const PipelineTitle = ({ p, number }: { p: Pipeline, number?: number, }) => (
  <span className="wf-map-title">
    <Name className="wf-map-title-name">
      <Highlight text={p.name}/>
    </Name>
    {(number || p.attempt > 1) && <span className="wf-map-attempt">#{number ?? p.attempt}</span>}
  </span>
);

export const paramOrder = (runs: Pipeline[]) => {
  const values = (name: string) => runs.map((r) => paramsOf(r).find((v) => v.name === name)?.value ?? ``);
  const rate = (name: string) => ({ name, different: new Set(values(name)).size, longest: Math.max(...values(name).map((v) => v.length)) });
  return [...new Set(runs.flatMap((r) => paramsOf(r).map((v) => v.name)))]
    .sort()
    .map(rate)
    .sort((a, b) => b.different - a.different || (a.different > 1 ? a.longest - b.longest : 0))
    .map((x) => x.name);
};

const inOrder = (p: Pipeline, order: string[], query = ``) => {
  const rank = (v: { name: string, value: string, }) => (query && `${v.name}=${v.value}`.toLowerCase().includes(query) ? -1 : order.indexOf(v.name));
  return paramsOf(p).sort((a, b) => rank(a) - rank(b));
};

const LINE_ROOM = 49;
const VALUE_ROOM = 20;

export const nameWidth = (runs: Pipeline[], order: string[], query = ``) =>
  Math.min(LINE_ROOM - 2 - VALUE_ROOM, Math.max(0, ...runs.flatMap((r) => inOrder(r, order, query).slice(0, PARAM_LINES).map((v) => v.name.length))));

export const restLabel = (p: Pipeline, names: number) => {
  const all = paramsOf(p);
  if (all.length > PARAM_LINES) return `+${all.length - PARAM_LINES} more`;
  return all.some((v) => v.name.length > names || v.value.replace(/[\u1100-\uffff]/g, `xx`).length > LINE_ROOM - 2 - names) ? `all` : null;
};

export const ParamLines = ({ p, order, names, query = `` }: { p: Pipeline, order: string[], names: number, query?: string, }) => {
  const shown = inOrder(p, order, query).slice(0, PARAM_LINES);
  if (!shown.length) return null;
  const rest = restLabel(p, names);
  return (
    <span className="wf-map-param-lines">
      {shown.map((v, i) => (
        <span key={v.name} className="wf-map-param-line" style={rest && i === shown.length - 1 ? { paddingRight: `${rest.length + 2}ch` } : undefined}>
          <span className="wf-map-param-name" style={{ flex: `none`, width: `calc(${names}ch + .5px)` }}>{v.name}</span>
          <span className="wf-map-param-value">{v.value}</span>
        </span>
      ))}
    </span>
  );
};

const HOVER_MS = 250;

export const ParamsButton = ({ p, label }: { p: Pipeline, label: string | null, }) => {
  const by = useId();
  const timer = useRef(0);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  if (!label) return null;
  return (
    <button
      className="wf-map-params-more nopan"
      data-popover-trigger=""
      aria-haspopup="dialog"
      aria-label={label === `all` ? `Show all parameters` : `${label} parameters`}
      aria-expanded={popover.value?.by === by}
      onMouseMove={(e) => {
        if (timer.current) return;
        const button = e.currentTarget;
        timer.current = window.setTimeout(() => toggleParams(p.id, by, button, true), HOVER_MS);
      }}
      onMouseLeave={() => {
        window.clearTimeout(timer.current);
        timer.current = 0;
      }}
      onClick={(e) => {
        e.stopPropagation();
        window.clearTimeout(timer.current);
        toggleParams(p.id, by, e.currentTarget);
      }}
    >
      {label}
    </button>
  );
};

export const Params = ({ p, order, room }: { p: Pipeline, order: string[], room: number, }) => {
  const all = inOrder(p, order);
  if (!all.length) return null;
  const label = (most: number) => (all.length > most ? `+${all.length - most} more` : `all`);
  const most = `${all.slice(0, 2).map((v) => `${v.name}=${v.value}`).join(` `)}${label(2)}`.length <= room ? 2 : 1;
  return (
    <span className="wf-map-pipeline-params">
      <span className="wf-map-params-list" title={paramsOf(p).map((v) => `${v.name}=${v.value}`).join(`\n`)}>
        {all.slice(0, most).map((v) => (
          <span key={v.name} className="wf-map-param">
            <span className="wf-map-param-name" style={{ minWidth: `${Math.min(v.name.length, 8)}ch`, maxWidth: `calc(round(down, 100% - ${v.value.length + 1}ch + .05px, 1ch) + .5px)` }}>{v.name}</span>
            <span className="wf-map-param-eq">=</span>
            <span className="wf-map-param-value">{v.value}</span>
          </span>
        ))}
      </span>
      <ParamsButton p={p} label={label(most)}/>
    </span>
  );
};

export const latestRerun = (p: Pipeline): Pipeline | null => {
  const reruns = (q: Pipeline): Pipeline[] => q.children.filter((c) => c.trigger === `PIPELINE_PARTIAL_RERUN`).flatMap((c) => [c, ...reruns(c)]);
  return reruns(p).reduce<Pipeline | null>((a, c) => (!a || (c.createdAt ?? 0) >= (a.createdAt ?? 0) ? c : a), null);
};

export const rerunLabel = (rerun: Pipeline) => `Failed jobs rerun: ${STATUS_LABEL[rerun.status].toLowerCase()}`;

export const RerunMark = ({ p, tip = true }: { p: Pipeline, tip?: boolean, }) => {
  const last = latestRerun(p);
  if (!last) return null;
  const label = rerunLabel(last);
  return (
    <span className="wf-map-rerun-mark" role="img" aria-label={label} data-tippy-content={tip ? label : undefined}>
      <span className="material-symbols-outlined" aria-hidden="true">replay</span>
      <StatusIcon status={last.status} size={12}/>
    </span>
  );
};

export const TimeAgo = ({ at }: { at: number, }) => {
  const datetime = new Date(at * 1000).toISOString();
  return <time-ago key={datetime} datetime={datetime} always-relative/>;
};

const TRIGGER_ICON: Record<string, string> = {
  INITIAL_WORKFLOW: `commit`,
  WORKFLOW_RERUN: `replay`,
  API: `api`,
  SCHEDULED_RUN: `schedule`,
  SCHEDULED_MANUAL_RUN: `play_arrow`,
  PIPELINE_PARTIAL_RERUN: `replay`,
  MANUAL_PROMOTION: `person`,
  AUTO_PROMOTION: `bolt`,
};

export const exactTime = (at: number) =>
  new Date(at * 1000).toLocaleString(undefined, { weekday: `short`, day: `numeric`, month: `short`, year: `numeric`, hour: `2-digit`, minute: `2-digit` });

export const triggerText = (p: Pipeline) => {
  const t = p.triggerer;
  return t ? [t.text, t.link?.label, t.owner && `by ${t.owner}`].filter(Boolean).join(` `) : null;
};

export const Triggered = ({ p }: { p: Pipeline, }) => {
  const t = p.triggerer;
  if (!t) return null;
  const tip = [
    triggerText(p),
    p.createdAt && exactTime(p.createdAt),
    t.stopped && (t.stopped_by ? `Stopped by ${t.stopped_by}` : stopReason(p)?.label ?? `Stopped`),
  ]
    .filter(Boolean)
    .join(` · `);
  const body = (
    <>
      <span className="material-symbols-outlined" aria-hidden="true">{TRIGGER_ICON[p.trigger] ?? `play_arrow`}</span>
      {p.createdAt && formatAgo(now.value - p.createdAt)}
    </>
  );
  return t.link ? (
    <a className="wf-map-triggered" href={t.link.url} aria-label={tip} data-tippy-content={tip} onClick={(e) => e.stopPropagation()}>
      {body}
    </a>
  ) : (
    <span className="wf-map-triggered" role="img" aria-label={tip} data-tippy-content={tip}>
      {body}
    </span>
  );
};

export const StopReason = ({ p, open, onToggle }: { p: Pipeline, open?: boolean, onToggle?: () => void, }) => {
  const reason = stopReason(p);
  if (!reason) return null;
  if (onToggle) {
    return (
      <button
        className="wf-map-reason"
        aria-expanded={open}
        aria-label={`${reason.label}: why ${p.name} stopped`}
        data-tippy-content={reason.detail}
        onClick={(e) => {
          e.stopPropagation();
          onToggle();
        }}
      >
        {reason.label}
        <span className="material-symbols-outlined" aria-hidden="true">{open ? `expand_less` : `expand_more`}</span>
      </button>
    );
  }
  return (
    <span className="wf-map-reason" role="note" aria-label={`${reason.label}: ${reason.detail}`} data-tippy-content={reason.detail}>
      {reason.label}
    </span>
  );
};

export const StopDetails = ({ p }: { p: Pipeline, }) => {
  const reason = stopReason(p);
  if (!reason) return null;
  const ran = p.runningAt && p.doneAt ? `ran ${formatDuration(p.doneAt - p.runningAt)}` : null;
  const second = [triggerText(p), p.createdAt && exactTime(p.createdAt), ran].filter(Boolean).join(` · `);
  return (
    <div className="wf-map-details" role="region" aria-label={`Why ${p.name} stopped`}>
      <div className="wf-map-details-row" title={reason.detail}>
        <StatusIcon status={p.status} size={14}/>
        <span>{reason.detail}</span>
      </div>
      <div className="wf-map-details-row wf-map-details-when" title={second}>
        {second}
      </div>
    </div>
  );
};

export const Counts = ({ jobs }: { jobs: Job[], }) => {
  const c = countJobs(jobs);
  return (
    <span className="wf-map-counts">
      {([`failed`, `running`, `queued`, `stopped`] as Status[])
        .filter((s) => c[s])
        .map((s) => (
          <span key={s} className="wf-map-count" title={`${c[s]} ${STATUS_LABEL[s].toLowerCase()}`}>
            <StatusIcon status={s} size={12}/>
            {c[s]}
          </span>
        ))}
    </span>
  );
};
