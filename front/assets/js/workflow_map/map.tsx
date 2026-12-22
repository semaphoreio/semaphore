import { JSX } from "preact";
import { useEffect, useMemo, useRef, useState } from "preact/hooks";
import { computed, signal } from "@preact/signals";
import { BaseEdge, Background, Controls, Edge, EdgeLabelRenderer, EdgeProps, Handle, MiniMap, Node, NodeProps, Panel, Position, ReactFlow, ReactFlowProvider, useReactFlow, useStore } from "@xyflow/react";
import { Block, Pipeline, Promotion, Status, Workflow, afterFails, blockStatus, formatAgo, paramsOf, pipelineJobs, plural, rollup, stopReason } from "./model";
import { FocusTarget, Hits, focus, hits, layoutError, now, popover, rerunPipeline, selected, stopPipeline, togglePopover, workflow } from "./store";
import { GROUP, GROUP_ROWS, MapLayout, Point, Tab, groupLabel, groupOf, groupRows, layoutMap, promotionLabel, rowHeight, rowTop, runNumber, tabBlocks } from "./layout";
import { PromoteButton } from "./promote";
import { Chips, Search, Stepper } from "./toolbar";
import { BlockCard, BlockSummary, Chevron, Counts, Duration, Name, ParamLines, Params, ParamsButton, PipelineTitle, RerunMark, StatusBar, StatusIcon, StopDetails, StopReason, Triggered, nameWidth, paramOrder, exactTime, latestRerun, plainClick, rerunLabel, restLabel } from "./ui";
import { blockSize, jobRow } from "./lines";

const CARD = { w: 300, h: 72 };

const CLICKABLE = { pointerEvents: `all` as const };

export const openPipelines = signal<Set<string>>(new Set());
export const openBlocks = signal<Set<string>>(new Set());
export const openDetails = signal<Set<string>>(new Set());
export const DETAILS_H = 48;
export const detailsBand = (p: Pipeline, open: Set<string>) => (open.has(p.id) && stopReason(p) ? DETAILS_H : 0);
const hovered = signal<string | null>(null);
export const pipelineTabs = signal<Map<string, Tab>>(new Map());
const tabOf = (p: Pipeline): Tab => pipelineTabs.value.get(p.id) ?? `run`;
const bare = (b: Block) => Boolean(b.init || b.after);

const lineage = computed(() => {
  const start = hovered.value && workflow.value?.blocks.get(hovered.value);
  if (!start) return null;
  const chain = new Set<string>([start.id]);
  const up = (b: typeof start) =>
    b.deps.forEach((d) => {
      if (!chain.has(d.id)) chain.add(d.id), up(d);
    });
  const down = (b: typeof start) =>
    b.pipeline.blocks.forEach((next) => {
      if (next.deps.includes(b) && !chain.has(next.id)) chain.add(next.id), down(next);
    });
  up(start);
  down(start);
  return { chain, pipelineId: start.pipeline.id };
});

export interface Target { id: string, how: `fit` | `focus` | `all` | `keep` | `open`, job?: number, at?: Point, }
export let target: Target | null = null;
export const laidOut: { current: MapLayout | null, } = { current: null };

const READABLE = 0.75;
const GLIDE_MS = 250;
const EDGE = 40;
const TOOLS = 64;

interface Box { x: number, y: number, w: number, h: number, }
export interface View { x: number, y: number, zoom: number, }

export function nextView(how: `fit` | `focus` | `keep` | `open`, box: Box, pad: number, v: View, vw: number, vh: number, at?: Point): View | null {
  if (how !== `fit` && how !== `focus`) {
    const kept = { x: v.x - (box.x - at.x) * v.zoom, y: v.y - (box.y - at.y) * v.zoom, zoom: v.zoom };
    if (how !== `open`) return kept;
    const into = (start: number, size: number, room: number) => {
      const end = start + size * v.zoom;
      return start < EDGE ? EDGE - start : end > room - EDGE ? Math.max(room - EDGE - end, EDGE - start) : 0;
    };
    return { x: kept.x + into(box.x * v.zoom + kept.x, box.w, vw), y: kept.y + into(box.y * v.zoom + kept.y, box.h, vh), zoom: v.zoom };
  }
  const fit = Math.max(0.1, Math.min(1, vw / (box.w * pad), vh / (box.h * pad)));
  const wide = Math.max(0.1, Math.min(1, vw / (box.w * pad)));
  const zoom = how === `fit` ? Math.max(fit, Math.min(wide, READABLE)) : Math.max(v.zoom, Math.min(READABLE, fit));
  const left = box.x * v.zoom + v.x;
  const top = box.y * v.zoom + v.y;
  const shown = left >= EDGE && top >= EDGE && left + box.w * v.zoom <= vw - EDGE && top + box.h * v.zoom <= vh - EDGE;
  if (how === `focus` && zoom === v.zoom && shown) return null;
  const place = (start: number, size: number, room: number, edge: number, slack: number) => (size * zoom > room - slack ? edge - start * zoom : room / 2 - (start + size / 2) * zoom);
  return { x: place(box.x, box.w, vw, EDGE, how === `focus` ? 2 * EDGE : 0), y: place(box.y, box.h, vh, TOOLS, 2 * TOOLS), zoom };
}

export function firstView(wf: Workflow, L: MapLayout, all: Box, v: View, vw: number, vh: number): View {
  const root = L.pipelines.get(wf.root.id);
  const whole = nextView(`fit`, all, 1.12, v, vw, vh);
  const zoom = Math.max(0.1, Math.min(READABLE, vw / (root.w * 1.12)));
  const lowest = Math.max(TOOLS, vh - TOOLS - root.h * whole.zoom);
  if (whole.zoom >= zoom && whole.y + root.y * whole.zoom <= lowest) return whole;
  const right = root.x + (vw - EDGE) / zoom;
  const fired = wf.pipelines.filter((p) => p.parent === wf.root).map((p) => L.groups.get(groupOf(p)?.id) ?? L.pipelines.get(p.id));
  const above = Math.min(root.y, ...fired.filter((b) => b.x + CARD.w <= right).map((b) => b.y));
  const top = Math.max(above, Math.min(root.y, root.y + root.h - (vh - 2 * TOOLS) / zoom));
  return { x: EDGE - root.x * zoom, y: TOOLS - top * zoom, zoom };
}

export const aim = (next: Target | null) => {
  target = next;
};

export const closeAllPipelines = () => {
  aim({ id: ``, how: `all` });
  openPipelines.value = new Set();
};

const toggle = (s: typeof openPipelines, id: string, on?: boolean) => {
  const next = new Set(s.value);
  (on ?? !next.has(id)) ? next.add(id) : next.delete(id);
  s.value = next;
};

export function reveal(wf: Workflow, f: FocusTarget) {
  const block = f.kind === `job` ? wf.jobs.get(f.id)?.block : f.kind === `block` ? wf.blocks.get(f.id) : null;
  const p = block ? block.pipeline : wf.pipelineById.get(f.id);
  if (!p) return false;
  const job = f.kind === `job` ? block.jobs.findIndex((j) => j.key === f.id) : undefined;
  const tab: Tab = block?.after ? `after` : block?.init ? `init` : `run`;
  if (block && tab !== tabOf(p)) pipelineTabs.value = new Map(pipelineTabs.value).set(p.id, tab);
  aim({ id: block?.id ?? p.id, how: `focus`, job });
  if (!openPipelines.value.has(p.id)) toggle(openPipelines, p.id, true);
  if (f.kind === `job` && !openBlocks.value.has(block.id)) toggle(openBlocks, block.id, true);
  return true;
}

export function openMatches(h: Hits) {
  aim({ id: ``, how: `all` });
  const sides = new Map<string, Set<Tab>>();
  for (const b of h.blocks) sides.set(b.pipeline.id, (sides.get(b.pipeline.id) ?? new Set<Tab>()).add(b.after ? `after` : `run`));
  const tabs = new Map(pipelineTabs.value);
  for (const [id, s] of sides) {
    if (s.size === 1) tabs.set(id, [...s][0]);
    else if (tabs.get(id) === `init`) tabs.set(id, `run`);
  }
  pipelineTabs.value = tabs;
  openPipelines.value = new Set([...openPipelines.value, ...[...h.pipelines].map((p) => p.id)]);
  if (h.ordered.length <= 40) openBlocks.value = new Set([...openBlocks.value, ...[...h.blocks].map((b) => b.id)]);
}

const PipelineActions = ({ p, compact }: { p: Pipeline, compact?: boolean, }) => {
  const [busy, setBusy] = useState<`stop` | `rerun` | null>(null);
  if (!p.stopUrl && !p.rebuildUrl && !p.promotions?.length) return null;
  const run = async (kind: `stop` | `rerun`) => {
    setBusy(kind);
    const error = await (kind === `stop` ? stopPipeline(p) : rerunPipeline(p));
    setBusy(null);
    const notice = (window as unknown as { Notice?: { notice: (m: string) => void, error: (m: string) => void, }, }).Notice;
    if (error) notice?.error(error);
    else notice?.notice(kind === `stop` ? `${p.name} will be stopped shortly.` : `Rerunning the failed jobs of ${p.name}.`);
  };
  return (
    <span className="wf-map-actions" onClick={(e) => e.stopPropagation()} onKeyDown={(e) => e.stopPropagation()}>
      {p.stopUrl && (
        <button
          className="btn btn-secondary btn-tiny wf-map-outline wf-map-outline-red"
          disabled={busy !== null}
          aria-label={compact ? `Stop ${p.name}` : undefined}
          data-tippy-content="Stops this pipeline"
          onClick={() => void run(`stop`)}
        >
          {compact ? <span className="material-symbols-outlined" aria-hidden="true">stop</span> : busy === `stop` ? `Stopping…` : `Stop`}
        </button>
      )}
      {p.rebuildUrl && (
        <button
          className="btn btn-secondary btn-tiny wf-map-outline wf-map-outline-grey"
          disabled={busy !== null}
          aria-label={compact ? `Rerun the failed jobs of ${p.name}` : undefined}
          data-tippy-content="Reruns only the jobs in this pipeline that did not pass, keeping the ones that did"
          onClick={() => void run(`rerun`)}
        >
          {compact ? <span className="material-symbols-outlined" aria-hidden="true">replay</span> : busy === `rerun` ? `Rerunning…` : `Rerun failed`}
        </button>
      )}
      <PromoteButton p={p} compact={compact}/>
    </span>
  );
};

export const CardMeta = ({ p }: { p: Pipeline, }) => {
  const h = hits.value;
  const n = h.perPipeline.get(p) ?? 0;
  const jobs = pipelineJobs(p);
  const afterFailed = afterFails(p);
  return (
    <span className="wf-map-card-row wf-map-card-meta">
      {p.errorHtml ? (
        <span className="wf-map-error">Pipeline failed to start · see why</span>
      ) : !p.blocks ? (
        <span>Loading blocks…</span>
      ) : !p.blocks.length && p.initJob ? (
        <span>
          {p.initJob.status === `running` || p.initJob.status === `pending` ? `Initializing` : `Initialization`} ·{` `}
          <a href={p.initJob.url} onClick={(e) => e.stopPropagation()}>
          log
          </a>
        </span>
      ) : stopReason(p) ? (
        <StopReason p={p}/>
      ) : (
        <span>
          {plural(p.blocks.length, `block`)} · {plural(jobs.length, `job`)}
        </span>
      )}
      <span className="wf-map-card-end">
        {h.active ? (
          <span className={`wf-map-match ${n ? `` : `zero`}`}>{n} matching</span>
        ) : (
          <>
            <Counts jobs={jobs.filter((j) => !j.block.after)}/>
            {afterFailed > 0 && (
              <span className="wf-map-after-mark" role="img" aria-label={`After pipeline: ${plural(afterFailed, `failed job`)}`} data-tippy-content="The after pipeline failed">
                <span className="material-symbols-outlined" aria-hidden="true">warning</span>
                {afterFailed}
              </span>
            )}
          </>
        )}
        <Duration start={p.runningAt} end={p.doneAt} running={p.status === `running`}/>
        {p.triggerer && <span className="wf-map-sep" aria-hidden="true"/>}
        <Triggered p={p}/>
      </span>
    </span>
  );
};

export const CardBar = ({ p }: { p: Pipeline, }) => (p.blocks ? <StatusBar jobs={pipelineJobs(p).filter((j) => !j.block.after)}/> : <span className="wf-map-bar loading"/>);

const CardNode = ({ data, positionAbsoluteX, positionAbsoluteY }: NodeProps<Node<{ id: string, }>>) => {
  const p = workflow.value?.pipelineById.get(data.id);
  const h = hits.value;
  if (!p) return null;
  const n = h.perPipeline.get(p) ?? 0;
  const open = (card: Element) => {
    selected.value = p.id;
    if (p.errorHtml) return togglePopover(`error`, p.id, card);
    aim({ id: p.id, how: `open`, at: { x: positionAbsoluteX, y: positionAbsoluteY } });
    toggle(openPipelines, p.id, true);
  };
  return (
    <div
      role="button"
      tabIndex={0}
      data-popover-trigger={p.errorHtml ? `` : undefined}
      aria-expanded={p.errorHtml ? undefined : false}
      className={`wf-map-card ${p.status === `failed` ? `failed` : ``} ${selected.value === p.id ? `selected` : ``} ${h.active && !n ? `dim` : ``}`}
      onClick={(e) => plainClick(e, open)}
      onKeyDown={(e) => (e.key === `Enter` || e.key === ` `) && (e.preventDefault(), open(e.currentTarget))}
    >
      <Handle type="target" id="in" position={Position.Left} isConnectable={false}/>
      <span className="wf-map-card-row">
        {!p.errorHtml && <Chevron open={false}/>}
        <StatusIcon status={p.status} size={18}/>
        <span className="wf-map-card-title">
          <NumberedTitle p={p}/>
        </span>
        <PipelineActions p={p} compact/>
      </span>
      <CardBar p={p}/>
      <CardMeta p={p}/>
      <Handle type="source" id="out" position={Position.Right} isConnectable={false}/>
    </div>
  );
};

export const BlocksToggle = ({ pipelines, anchor }: { pipelines: Pipeline[], anchor: Target | null, }) => {
  const blocks = pipelines.flatMap((p) => p.blocks ?? []);
  const open = blocks.length > 0 && blocks.every((b) => openBlocks.value.has(b.id));
  return (
    <button
      className="btn btn-secondary btn-small wf-map-blocks-toggle"
      data-tippy-content={`${open ? `Collapses` : `Expands`} the blocks of every open pipeline`}
      disabled={blocks.length === 0}
      onClick={() => {
        aim(anchor);
        const next = new Set(openBlocks.value);
        blocks.forEach((b) => (open ? next.delete(b.id) : next.add(b.id)));
        openBlocks.value = next;
      }}
    >
      <span className="material-symbols-outlined" aria-hidden="true">{open ? `unfold_less` : `unfold_more`}</span>
      {open ? `Collapse all blocks` : `Expand all blocks`}
    </button>
  );
};

export const PipelineTabs = ({ p, at }: { p: Pipeline, at: Point, }) => {
  const current = tabOf(p);
  const after = p.blocks?.find((b) => b.after);
  const run = (p.blocks ?? []).filter((b) => !b.after);
  const started = after?.jobs.filter((j) => j.startedAt) ?? [];
  const start = started.length ? Math.min(...started.map((j) => j.startedAt)) : null;
  const end = after?.jobs.every((j) => j.finishedAt) ? Math.max(...after.jobs.map((j) => j.finishedAt)) : null;
  const afterFailed = afterFails(p);
  const tabs: { id: Tab, label: string, hint: string, status: Status, start: number | null, end: number | null, }[] = [
    p.initJob && { id: `init` as Tab, label: `Init`, hint: `Initialization`, status: p.initJob.status, start: p.initJob.started_at, end: p.initJob.finished_at },
    { id: `run` as Tab, label: `Run`, hint: `Blocks and jobs`, status: rollup(run.map(blockStatus)), start: p.runningAt, end: p.doneAt },
    after && { id: `after` as Tab, label: `After`, hint: `After pipeline`, status: blockStatus(after), start, end },
  ].filter(Boolean);
  if (tabs.length < 2) return null;
  return (
    <div
      className="wf-map-tabs"
      role="tablist"
      aria-label={`Phases of ${p.name}`}
      onKeyDown={(e) => {
        const step = e.key === `ArrowRight` ? 1 : e.key === `ArrowLeft` ? -1 : 0;
        if (!step) return;
        e.preventDefault();
        e.stopPropagation();
        const all = [...e.currentTarget.querySelectorAll<HTMLButtonElement>(`[role="tab"]`)];
        const next = all[(all.indexOf(document.activeElement as HTMLButtonElement) + step + all.length) % all.length];
        next.focus();
        next.click();
      }}
    >
      {tabs.map((t) => (
        <button
          key={t.id}
          role="tab"
          tabIndex={t.id === current ? 0 : -1}
          aria-selected={t.id === current}
          className={`wf-map-tab ${t.id === current ? `active` : ``} ${t.status === `failed` ? `failed` : ``}`}
          data-tippy-content={t.hint}
          onClick={(e) => {
            e.stopPropagation();
            aim({ id: p.id, how: `keep`, at });
            pipelineTabs.value = new Map(pipelineTabs.value).set(p.id, t.id);
          }}
        >
          <StatusIcon status={t.status} size={12}/>
          <span className="wf-map-tab-label">{t.label}</span>
          {t.id === `after` && afterFailed > 0 && (
            <span className="wf-map-tab-fails">· {afterFailed} failed</span>
          )}
          <Duration start={t.start} end={t.end} running={t.id === `run` ? p.status === `running` : t.end === null}/>
        </button>
      ))}
    </div>
  );
};

export const GroupList = ({ id, promotion, at }: { id: string, promotion: Promotion, at: Point, }) => {
  const h = hits.value;
  const total = promotion.pipelines.length;
  const order = paramOrder(promotion.pipelines);
  const names = nameWidth(promotion.pipelines, order);
  return (
    <div className="wf-map-group">
      <span className="material-symbols-outlined wf-map-group-icon" aria-hidden="true">stacks</span>
      <ul className="wf-map-group-rows" aria-label={`Runs of ${promotion.name}`}>
        {groupRows(promotion, (p) => openPipelines.value.has(p.id)).map((p) => {
          const event = promotion.events.find((e) => e.pipeline_id === p.id);
          const who = event?.auto ? `auto-promoted` : event?.author ?? `someone`;
          const number = runNumber(promotion, p);
          const rerun = latestRerun(p);
          const open = openPipelines.value.has(p.id);
          const flip = () => {
            selected.value = p.id;
            aim(open ? { id, how: `keep`, at } : { id: p.id, how: `focus` });
            toggle(openPipelines, p.id, !open);
          };
          return (
            <li key={p.id} style={{ height: rowHeight(p) }}>
              <div
                role="button"
                tabIndex={0}
                aria-expanded={open}
                className={`wf-map-group-row ${p.status === `failed` ? `failed` : ``} ${open ? `open` : ``} ${selected.value === p.id ? `selected` : ``} ${h.active && !h.perPipeline.get(p) ? `dim` : ``}`}
                data-tippy-content={[`Run #${number}`, event?.auto ? who : `by ${who}`, p.createdAt && exactTime(p.createdAt), rerun && rerunLabel(rerun)].filter(Boolean).join(` · `)}
                onClick={(e) => plainClick(e, flip)}
                onKeyDown={(e) => (e.key === `Enter` || e.key === ` `) && (e.preventDefault(), flip())}
              >
                <StatusIcon status={p.status} size={14}/>
                <PipelineTitle p={p} number={number}/>
                <RerunMark p={p} tip={false}/>
                <span className="wf-map-group-ago">{p.createdAt && formatAgo(now.value - p.createdAt)}</span>
                {event?.auto ? (
                  <span className="wf-map-avatar auto" role="img" aria-label={who}>
                    <span className="material-symbols-outlined" aria-hidden="true">bolt</span>
                  </span>
                ) : event?.author_avatar ? (
                  <img className="wf-map-avatar" src={event.author_avatar} alt={who}/>
                ) : (
                  <span className="wf-map-avatar" role="img" aria-label={who}>
                    {who.split(/\s+/).slice(0, 2).map((w) => w[0]?.toUpperCase()).join(``)}
                  </span>
                )}
                <ParamLines p={p} order={order} names={names}/>
              </div>
              <ParamsButton p={p} label={restLabel(p, names)}/>
            </li>
          );
        })}
      </ul>
      <button
        className="wf-map-group-filter"
        data-popover-trigger=""
        aria-haspopup="dialog"
        aria-expanded={(popover.value?.under ?? popover.value)?.id === id}
        data-tippy-content="Filters the runs by name, parameter or person"
        onClick={(e) => togglePopover(`runs`, id, e.currentTarget, e.currentTarget.closest(`.wf-map-group`))}
      >
        <span className="material-symbols-outlined" aria-hidden="true">search</span>
        {total > GROUP_ROWS ? `Show all ${total} runs` : `Filter runs`}
      </button>
    </div>
  );
};

const GroupNode = ({ data, positionAbsoluteX, positionAbsoluteY }: NodeProps<Node<{ id: string, }>>) => {
  const g = workflow.value?.pipelines.map(groupOf).find((x) => x?.id === data.id);
  if (!g) return null;
  const rows = groupRows(g.promotion, (p) => openPipelines.value.has(p.id));
  return (
    <>
      <Handle type="target" id="in" position={Position.Left} isConnectable={false} style={{ top: GROUP.row / 2 }}/>
      <GroupList id={data.id} promotion={g.promotion} at={{ x: positionAbsoluteX, y: positionAbsoluteY }}/>
      {rows.map((p, i) => (
        <Handle key={p.id} type="source" id={p.id} position={Position.Right} isConnectable={false} style={{ top: rowTop(rows, i) + GROUP.row / 2 }}/>
      ))}
    </>
  );
};

const NumberedTitle = ({ p }: { p: Pipeline, }) => <PipelineTitle p={p} number={groupOf(p)?.number}/>;

export const PipelineHead = ({ p, at, w }: { p: Pipeline, at: Point, w: number, }) => {
  const order = paramOrder(groupOf(p)?.promotion.pipelines ?? []);
  const line = w - 63;
  const file = Math.min(line * 0.4, p.yamlFile.length * 6.5 + 20);
  const reason = stopReason(p) ? stopReason(p).label.length * 6 + 40 : 0;
  const buttons = (p.stopUrl ? 48 : 0) + (p.rebuildUrl ? 89 : 0) + (p.promotions?.length ? 79 : 0);
  return (
    <div className="wf-map-pipeline-head">
      <div className="wf-map-pipeline-row">
        <button
          className="wf-map-collapse"
          aria-label={`Collapse ${p.name}`}
          aria-expanded={true}
          onClick={(e) => {
            e.stopPropagation();
            const g = groupOf(p);
            const box = g && laidOut.current?.groups.get(g.id);
            aim(box ? { id: g.id, how: `keep`, at: box } : { id: p.id, how: `keep`, at });
            toggle(openPipelines, p.id, false);
          }}
        >
          <Chevron open/>
        </button>
        <StatusIcon status={p.status} size={18}/>
        <span className="wf-map-pipeline-title">
          <NumberedTitle p={p}/>
        </span>
        <Counts jobs={pipelineJobs(p).filter((j) => !j.block.after)}/>
        <Duration start={p.runningAt} end={p.doneAt} running={p.status === `running`}/>
        {p.triggerer && <span className="wf-map-sep" aria-hidden="true"/>}
        <Triggered p={p}/>
      </div>
      <div className="wf-map-pipeline-row wf-map-pipeline-sub">
        <Name className="wf-map-pipeline-meta">{p.yamlFile}</Name>
        <Params p={p} order={order} room={Math.floor((line - file - reason - buttons - 44) / 7.2)}/>
        <StopReason
          p={p}
          open={openDetails.value.has(p.id)}
          onToggle={() => {
            aim({ id: p.id, how: `keep`, at });
            toggle(openDetails, p.id);
          }}
        />
        <PipelineActions p={p}/>
      </div>
    </div>
  );
};

const PipelineNode = ({ data, width, positionAbsoluteX, positionAbsoluteY }: NodeProps<Node<{ id: string, }>>) => {
  const p = workflow.value?.pipelineById.get(data.id);
  const h = hits.value;
  if (!p) return null;
  const at = { x: positionAbsoluteX, y: positionAbsoluteY };
  return (
    <div className={`wf-map-pipeline ${selected.value === p.id ? `selected` : ``} ${h.active && !h.pipelines.has(p) ? `dim` : ``}`} onClick={(e) => plainClick(e, () => (selected.value = p.id))}>
      <Handle type="target" id="in" position={Position.Left} isConnectable={false} style={{ top: 34 }}/>
      <PipelineHead p={p} at={at} w={width}/>
      {detailsBand(p, openDetails.value) > 0 && <StopDetails p={p}/>}
      <PipelineTabs p={p} at={at}/>
      <Handle type="source" id="out" position={Position.Right} isConnectable={false} style={{ top: 34 }}/>
    </div>
  );
};

const BlockNode = ({ data, positionAbsoluteX, positionAbsoluteY }: NodeProps<Node<{ id: string, }>>) => {
  const b = workflow.value?.blocks.get(data.id);
  const h = hits.value;
  if (!b) return null;
  const flip = () => {
    aim({ id: b.id, how: `keep`, at: { x: positionAbsoluteX, y: positionAbsoluteY } });
    toggle(openBlocks, b.id);
  };
  const l = lineage.value;
  const inChain = l?.chain.has(b.id);
  return (
    <div
      className={`wf-map-node ${bare(b) ? `bare` : ``} ${h.active && !h.blocks.has(b) ? `dim` : ``} ${inChain ? `lit` : l?.pipelineId === b.pipeline.id ? `faded` : ``} ${hovered.value === b.id ? `hovered` : ``}`}
      onMouseEnter={() => (hovered.value = b.id)}
      onMouseLeave={() => hovered.value === b.id && (hovered.value = null)}
    >
      <Handle type="target" position={Position.Left} isConnectable={false}/>
      {bare(b) || openBlocks.value.has(b.id) ? (
        <BlockCard block={b} onHeaderClick={flip}/>
      ) : (
        <BlockSummary block={b} onClick={flip}/>
      )}
      <Handle type="source" position={Position.Right} isConnectable={false}/>
    </div>
  );
};

function rounded(pts: Point[], r = 10) {
  if (pts.length < 2) return ``;
  let d = `M${pts[0].x},${pts[0].y}`;
  for (let i = 1; i < pts.length - 1; i++) {
    const [a, b, c] = [pts[i - 1], pts[i], pts[i + 1]];
    const r1 = Math.min(r, Math.hypot(b.x - a.x, b.y - a.y) / 2, Math.hypot(c.x - b.x, c.y - b.y) / 2);
    const toward = (to: Point) => {
      const len = Math.hypot(to.x - b.x, to.y - b.y) || 1;
      return { x: b.x + ((to.x - b.x) / len) * r1, y: b.y + ((to.y - b.y) / len) * r1 };
    };
    const p1 = toward(a);
    const p2 = toward(c);
    d += ` L${p1.x},${p1.y} Q${b.x},${b.y} ${p2.x},${p2.y}`;
  }
  const last = pts[pts.length - 1];
  return `${d} L${last.x},${last.y}`;
}

type EdgeKind = `manual` | `auto` | `rerun`;
const KIND_ICON: Record<EdgeKind, string> = { manual: `person`, auto: `bolt`, rerun: `replay` };
const TONES = [`done`, `failed`, `running`, `queued`] as const;

export const edgeLook = (kind: EdgeKind | undefined, target: string) => {
  const wf = workflow.value;
  const b = wf?.blocks.get(target);
  const st = b ? blockStatus(b) : wf?.pipelineById.get(target)?.status;
  const tone = st === `running` || st === `queued` || st === `failed` ? st : `done`;
  return { className: `wf-map-edge-${tone}`, markerEnd: kind ? `url(#wf-map-arrow-${tone})` : undefined };
};

export const EdgeTag = ({ kind, label }: { kind?: EdgeKind, label: string, }) => (
  <>
    {kind && <span className="material-symbols-outlined wf-map-edge-kind" aria-hidden="true">{KIND_ICON[kind]}</span>}
    <Name>{label}</Name>
  </>
);

export const EdgeKey = () => {
  const [open, setOpen] = useState(false);
  const line = (kind: string) => (
    <svg width="44" height="12" aria-hidden="true">
      <path d="M2,6 L34,6" className={`wf-map-legend-line ${kind}`}/>
      {kind !== `opened` && <path d="M33,1 L42,6 L33,11 Z" className="wf-map-arrow-done"/>}
    </svg>
  );
  const rows: { text: string, sample: JSX.Element, }[] = [
    { text: `Promoted by a person`, sample: line(`manual`) },
    { text: `Promoted automatically`, sample: line(`auto`) },
    { text: `Rerun of failed jobs`, sample: line(`rerun`) },
    { text: `Run opened from a group`, sample: line(`opened`) },
    { text: `Line colour: failed / running / queued`, sample: <span className="wf-map-legend-swatches">{[`failed`, `running`, `queued`].map((t) => <i key={t} className={`wf-map-st-${t}`}/>)}</span> },
  ];
  return (
    <div className="wf-map-key">
      <svg className="wf-map-arrow-defs" width="0" height="0" aria-hidden="true">
        <defs>
          {TONES.map((t) => (
            <marker key={t} id={`wf-map-arrow-${t}`} viewBox="0 0 10 10" refX="9" refY="5" markerWidth="10" markerHeight="10" markerUnits="userSpaceOnUse" orient="auto-start-reverse">
              <path d="M0,0 L10,5 L0,10 Z" className={`wf-map-arrow-${t}`}/>
            </marker>
          ))}
        </defs>
      </svg>
      <button className="btn btn-secondary btn-small" aria-expanded={open} onClick={() => setOpen(!open)}>
        Legend
      </button>
      {open && (
        <div className="wf-map-legend" role="list" aria-label="What the lines mean">
          {rows.map(({ text, sample }) => (
            <div key={text} className="wf-map-legend-row" role="listitem">
              {sample}
              <span>{text}</span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
};

const RouteEdge = ({ id, data, source, target }: EdgeProps<Edge<{ points: Point[], label?: string, labelAt?: Point, kind?: EdgeKind, }>>) => {
  const l = lineage.value;
  const state = !l || !source.startsWith(`${l.pipelineId}/`) ? `` : l.chain.has(source) && l.chain.has(target) ? `wf-map-edge-lit` : `wf-map-edge-faded`;
  const look = edgeLook(data.kind, target);
  return (
    <>
      <BaseEdge id={id} path={rounded(data.points)} className={`${state} ${look.className}`} markerEnd={look.markerEnd}/>
      {data.label && data.labelAt && (
        <EdgeLabelRenderer>
          <div className="wf-map-edge-label" style={{ transform: `translate(-50%, -50%) translate(${data.labelAt.x}px, ${data.labelAt.y}px)` }}>
            <EdgeTag kind={data.kind} label={data.label}/>
          </div>
        </EdgeLabelRenderer>
      )}
    </>
  );
};

const nodeTypes = { card: CardNode, pipeline: PipelineNode, block: BlockNode, promotion: GroupNode };
const edgeTypes = { route: RouteEdge };

export function build(wf: Workflow, L: MapLayout) {
  const nodes: Node[] = [];
  const edges: Edge[] = [];
  const from = (q: Pipeline) => {
    if (L.pipelines.has(q.id)) return { source: q.id, sourceHandle: `out` };
    const g = groupOf(q);
    return g && L.groups.has(g.id) ? { source: g.id, sourceHandle: q.id } : null;
  };
  for (const p of wf.pipelines) {
    const box = L.pipelines.get(p.id);
    if (!box) continue;
    nodes.push({ id: p.id, type: box.open ? `pipeline` : `card`, position: { x: box.x, y: box.y }, width: box.w, height: box.h, style: CLICKABLE, data: { id: p.id }, draggable: false, selectable: false });
    if (box.open) {
      const shown = tabBlocks(p, tabOf(p));
      for (const b of shown) {
        const bb = L.blocks.get(b.id);
        if (!bb) continue;
        nodes.push({ id: b.id, type: `block`, parentId: p.id, position: { x: bb.x, y: bb.y }, width: bb.w, height: bb.h, style: CLICKABLE, data: { id: b.id }, draggable: false, selectable: false });
        for (const d of b.deps.filter((x) => shown.includes(x))) {
          const id = `${d.id}->${b.id}`;
          edges.push({ id, type: `route`, source: d.id, target: b.id, className: `dep`, focusable: false, data: { points: L.routes.get(id) ?? [] } });
        }
      }
    }
    const g = groupOf(p);
    if (g && L.groups.has(g.id)) {
      const id = `${g.id}=>${p.id}`;
      edges.push({ id, type: `route`, source: g.id, sourceHandle: p.id, target: p.id, targetHandle: `in`, className: `promo opened`, focusable: false, data: { points: L.routes.get(id) ?? [] } });
    } else if (p.parent && from(p.parent)) {
      const kind: EdgeKind = p.trigger === `AUTO_PROMOTION` ? `auto` : p.trigger === `PIPELINE_PARTIAL_RERUN` ? `rerun` : `manual`;
      const id = `${p.parent.id}=>${p.id}`;
      edges.push({
        id,
        type: `route`,
        ...from(p.parent),
        target: p.id,
        targetHandle: `in`,
        className: `promo ${kind}`,
        focusable: false,
        data: { points: L.routes.get(id) ?? [], label: promotionLabel(p), labelAt: L.labels.get(id), kind },
      });
    }
  }
  for (const [id, box] of L.groups) {
    const g = wf.pipelines.map(groupOf).find((x) => x?.id === id);
    nodes.push({ id, type: `promotion`, position: { x: box.x, y: box.y }, width: box.w, height: box.h, style: CLICKABLE, data: { id }, draggable: false, selectable: false });
    if (!from(g.parent)) continue;
    const eid = `${g.parent.id}=>${id}`;
    const kind: EdgeKind = g.promotion.events.every((e) => e.auto) ? `auto` : `manual`;
    edges.push({
      id: eid,
      type: `route`,
      ...from(g.parent),
      target: id,
      targetHandle: `in`,
      className: `promo ${kind}`,
      focusable: false,
      data: { points: L.routes.get(eid) ?? [], label: groupLabel(g.promotion), labelAt: L.labels.get(eid), kind },
    });
  }
  return { nodes, edges };
}

const OPEN_FAILED = 5;

export const newestFailed = (pipelines: Pipeline[]) =>
  pipelines
    .filter((p) => p.status === `failed`)
    .sort((a, b) => (b.createdAt ?? 0) - (a.createdAt ?? 0))
    .slice(0, OPEN_FAILED)
    .map((p) => p.id);

export function seedBlocks(pipelines: Pipeline[], open: Set<string>, seeded: Set<string>, blocks: Set<string>): Set<string> | null {
  let next: Set<string> | null = null;
  for (const p of pipelines) {
    if (!open.has(p.id) || !p.blocks?.length || seeded.has(p.id)) continue;
    seeded.add(p.id);
    for (const b of p.blocks) {
      if (!blocks.has(b.id)) (next ??= new Set(blocks)).add(b.id);
    }
  }
  return next;
}

export function structureKey(wf: Workflow, open: Set<string>, openB: Set<string>, details: Set<string> = new Set()) {
  return wf.pipelines
    .map((p) => {
      const blocks = open.has(p.id) && p.blocks ? p.blocks.map((b) => `${b.name}:${b.deps.length}:${openB.has(b.id) ? b.jobs.length : `-`}`).join(`,`) : `closed`;
      const promotions = p.promotions?.map((promotion) => `${promotion.name}:${promotion.pipelines.length}`).join(`,`) ?? ``;
      const after = p.blocks?.find((b) => b.after);
      return `${p.id}${p.initJob ? `+init` : ``}${detailsBand(p, details) ? `+details` : ``}<${p.parent?.id ?? ``}>${blocks}[${promotions}]${after ? `+${openB.has(after.id) ? after.jobs.length : `-`}` : ``}`;
    })
    .join(`|`);
}

function boxOf(wf: Workflow, L: MapLayout, id: string) {
  const pb = L.pipelines.get(id) ?? L.groups.get(id);
  if (pb) return pb;
  const block = wf.blocks.get(id);
  const p = block && L.pipelines.get(block.pipeline.id);
  const bb = L.blocks.get(id);
  return p && bb && { x: p.x + bb.x, y: p.y + bb.y, w: bb.w, h: bb.h };
}

const WorkflowMap = () => {
  const rf = useReactFlow();
  const wf = workflow.value;
  const P = openPipelines.value;
  const B = openBlocks.value;
  const D = openDetails.value;
  const f = focus.value;
  const h = hits.value;
  const zoom = useStore((s) => s.transform[2]);
  const vw = useStore((s) => s.width);
  const vh = useStore((s) => s.height);
  const [layout, setLayout] = useState<MapLayout | null>(null);
  const handledSeq = useRef(0);
  const seeded = useRef(new Set<string>());
  const T = pipelineTabs.value;
  const key = wf ? `${structureKey(wf, P, B, D)}|${[...T].join(`,`)}` : ``;

  useEffect(() => {
    const next = wf && seedBlocks(wf.pipelines, P, seeded.current, openBlocks.value);
    if (next) openBlocks.value = next;
  }, [wf, P]);

  const wholeBox = (L: MapLayout) => {
    const boxes = [...L.pipelines.values(), ...L.groups.values()];
    const x = Math.min(...boxes.map((b) => b.x));
    const y = Math.min(...boxes.map((b) => b.y));
    return { x, y, w: Math.max(...boxes.map((b) => b.x + b.w)) - x, h: Math.max(...boxes.map((b) => b.y + b.h)) - y };
  };
  const fitAll = (L: MapLayout) => {
    void rf.setViewport(nextView(`fit`, wholeBox(L), 1.12, rf.getViewport(), vw, vh));
  };

  const go = (L: MapLayout, t: Target) => {
    if (!vw || !vh) return false;
    const p = wf.pipelineById.get(t.id);
    if (t.how === `all` || (!p && !wf.blocks.has(t.id) && !L.groups.has(t.id))) {
      fitAll(L);
      return true;
    }
    const laidOpen = p && L.pipelines.get(p.id)?.open;
    if (p && (P.has(p.id) ? p.blocks === null || (p.blocks.length && !laidOpen) : laidOpen)) return false;
    if (t.how === `fit` && p && p === wf.root && L.pipelines.has(p.id)) {
      void rf.setViewport(firstView(wf, L, wholeBox(L), rf.getViewport(), vw, vh));
      return true;
    }
    const b = boxOf(wf, L, t.id);
    const blk = t.job === undefined ? undefined : wf.blocks.get(t.id);
    const row = blk?.jobs[t.job] && jobRow(blk, t.job);
    if (!b || (blk && (!row || b.h < row.top))) return false;
    const box = row ? { x: b.x, y: b.y + row.top, w: b.w, h: row.h } : b;
    const v = rf.getViewport();
    if (t.how === `open`) void rf.setViewport(nextView(`keep`, box, 1, v, vw, vh, t.at));
    const next = nextView(t.how, box, p ? 1.12 : 1.6, v, vw, vh, t.at);
    const glide = (t.how === `focus` || t.how === `open`) && !window.matchMedia(`(prefers-reduced-motion: reduce)`).matches;
    if (next) void rf.setViewport(next, { duration: glide ? GLIDE_MS : 0, interpolate: `linear` });
    return true;
  };

  const settle = (L: MapLayout) => {
    if (target && go(L, target)) target = null;
  };

  useEffect(() => {
    if (!wf) return;
    let alive = true;
    document.fonts.ready
      .then(() => layoutMap(wf, (p) => P.has(p.id), (b) => blockSize(b, bare(b) || B.has(b.id)), CARD, (p) => detailsBand(p, D), (p) => T.get(p.id) ?? `run`))
      .then((L) => {
        if (!alive) return;
        laidOut.current = L;
        setLayout(L);
      })
      .catch(() => {
        if (alive) layoutError.value = `Couldn't lay out this workflow. Reload the page to try again.`;
      });
    return () => {
      alive = false;
    };
  }, [key]);

  const graph = useMemo(() => (layout && wf ? build(wf, layout) : null), [layout]);

  useEffect(() => {
    if (graph && layout) requestAnimationFrame(() => settle(layout));
  }, [graph, vw, vh]);

  useEffect(() => {
    if (!f || !wf || f.seq === handledSeq.current || !reveal(wf, f)) return;
    handledSeq.current = f.seq;
    if (layout) settle(layout);
  }, [f?.seq, wf]);

  if (!graph) return <div className="wf-map-loading">Loading the workflow…</div>;
  const lead = layout.pipelines.get(selected.value);
  return (
    <ReactFlow
      nodes={graph.nodes}
      edges={graph.edges}
      nodeTypes={nodeTypes}
      edgeTypes={edgeTypes}
      minZoom={0.05}
      maxZoom={2}
      panOnScroll
      onlyRenderVisibleElements
      nodesConnectable={false}
      nodesDraggable={false}
      elementsSelectable={false}
      zoomOnDoubleClick={false}
      onMoveStart={() => (popover.value = null)}
    >
      <Background gap={32} size={1.2}/>
      <Controls showInteractive={false} position="bottom-left"/>
      <MiniMap
        pannable
        zoomable
        position="bottom-right"
        style={{ width: 168, height: 110 }}
        maskStrokeColor="#000"
        maskStrokeWidth={3}
        nodeClassName={(n) => {
          const id = (n.data as { id: string, }).id;
          if (n.type === `block`) {
            const b = wf?.blocks.get(id);
            return `wf-map-mm-block ${b ? `wf-map-st-${blockStatus(b)}` : ``}`;
          }
          return `wf-map-mm-${n.type} wf-map-st-${wf?.pipelineById.get(id)?.status ?? `pending`}`;
        }}
      />
      <Panel position="top-left">
        <EdgeKey/>
      </Panel>
      <Panel position="top-right">
        <div className="wf-map-tools">
          <button className="btn btn-secondary btn-small" onClick={() => fitAll(layout)}>
            Fit workflow
          </button>
          <button className="btn btn-secondary btn-small" onClick={() => (aim({ id: ``, how: `all` }), (openPipelines.value = new Set(wf.pipelines.map((p) => p.id))))}>
            Open all pipelines
          </button>
          <button className="btn btn-secondary btn-small" onClick={closeAllPipelines}>
            Close all pipelines
          </button>
          <BlocksToggle pipelines={wf.pipelines.filter((p) => P.has(p.id))} anchor={lead ? { id: selected.value, how: `keep`, at: lead } : null}/>
          <span className="wf-map-zoom">{Math.round(zoom * 100)}%</span>
        </div>
      </Panel>
      <Panel position="bottom-center" className="wf-map-dock">
        <div className="wf-map-dock-bar">
          <Search/>
          <Chips/>
          <Stepper/>
          {h.active && (
            <button className="btn btn-secondary btn-small" onClick={() => openMatches(h)} disabled={!h.pipelines.size}>
              Open matches
            </button>
          )}
        </div>
      </Panel>
    </ReactFlow>
  );
};

export const MapCanvas = () => (
  <ReactFlowProvider>
    <WorkflowMap/>
  </ReactFlowProvider>
);
