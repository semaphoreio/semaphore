import { signal } from "@preact/signals";
import { useEffect, useRef, useState } from "preact/hooks";
import { Pipeline, Promotion, formatAgo } from "./model";
import { runNumber } from "./layout";
import { focusOn, now, popover, promote, togglePopover } from "./store";
import { Duration, Name, StatusIcon, TimeAgo } from "./ui";

export const promoting = signal<{ pipeline: Pipeline, promotion: Promotion, } | null>(null);

export const PromoteButton = ({ p, compact }: { p: Pipeline, compact?: boolean, }) => {
  if (!p.promotions?.length) return null;
  const n = p.promotions.length;
  return (
    <button
      className="btn btn-primary btn-tiny wf-map-promote"
      data-popover-trigger=""
      aria-haspopup="menu"
      aria-expanded={popover.value?.kind === `promote` && popover.value.id === p.id}
      aria-label={compact ? `Promote ${p.name}` : undefined}
      data-tippy-content={`Promote: ${n} ${n === 1 ? `promotion` : `promotions`}`}
      onClick={(e) => togglePopover(`promote`, p.id, e.currentTarget)}
    >
      {compact ? <span className="material-symbols-outlined" aria-hidden="true">rocket_launch</span> : `Promote ▾`}
    </button>
  );
};

export const RunCounts = ({ passed, failed }: { passed: number, failed: number, }) => (
  <span className="wf-map-counts">
    {passed > 0 && (
      <span className="wf-map-count" title={`${passed} passed`}>
        <StatusIcon status="passed" size={12}/>
        {passed}
      </span>
    )}
    {failed > 0 && (
      <span className="wf-map-count" title={`${failed} failed`}>
        <StatusIcon status="failed" size={12}/>
        {failed}
      </span>
    )}
  </span>
);

const FILTER_RUNS_FROM = 5;

export const PromotionRuns = ({ promotion }: { promotion: Promotion, }) => {
  const [filter, setFilter] = useState(``);
  const input = useRef<HTMLInputElement>(null);
  const list = useRef<HTMLUListElement>(null);
  useEffect(() => (input.current ?? list.current?.querySelector<HTMLAnchorElement>(`a`))?.focus(), []);
  const q = filter.trim().toLowerCase();
  const who = (run: Pipeline) => {
    const event = promotion.events.find((e) => e.pipeline_id === run.id);
    return event?.auto ? `auto-promoted` : `by ${event?.author ?? `someone`}`;
  };
  const all = [...promotion.pipelines].sort((a, b) => (b.createdAt ?? 0) - (a.createdAt ?? 0));
  const runs = all.filter((run) => [who(run), ...run.parameters.map((v) => `${v.name}=${v.value}`)].join(` `).toLowerCase().includes(q));
  const count = (status: string) => all.filter((run) => run.status === status).length;
  return (
    <div role="dialog" aria-label={`Runs of ${promotion.name}`}>
      <div className="wf-map-runs-head">
        <Name className="wf-map-runs-title">{promotion.name}</Name>
        <span className="wf-map-runs-total">{all.length} runs</span>
        <RunCounts passed={count(`passed`)} failed={count(`failed`)}/>
      </div>
      {all.length > FILTER_RUNS_FROM && (
        <input
          ref={input}
          type="text"
          className="form-control form-control-small wf-map-promotion-filter"
          placeholder="Filter by parameter or person"
          aria-label="Filter runs"
          value={filter}
          onInput={(e) => setFilter(e.currentTarget.value)}
        />
      )}
      {!runs.length && <p className="wf-map-promotion-none">No run matches “{filter.trim()}”</p>}
      <ul className="wf-map-run-rows" aria-label={`Runs of ${promotion.name}`} ref={list}>
        {runs.map((run) => {
          const params = run.parameters.filter((v) => v.value).sort((a, b) => (a.name < b.name ? -1 : 1));
          return (
            <li key={run.id}>
              <a
                className="wf-map-run-row"
                href={`?pipeline_id=${run.id}`}
                title={`Show run #${runNumber(promotion, run)} on the map`}
                onClick={(e) => {
                  if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
                  e.preventDefault();
                  popover.value = null;
                  focusOn(`pipeline`, run.id);
                }}
              >
                <StatusIcon status={run.status} size={14}/>
                <span className="wf-map-run-number">#{runNumber(promotion, run)}</span>
                <span className="wf-map-run-text">
                  {params.length > 0 && (
                    <span className="wf-map-run-params">
                      {params.map((v) => <span key={v.name}>{v.name}={v.value}</span>)}
                    </span>
                  )}
                  <span className="wf-map-run-who">{who(run)}</span>
                </span>
                <Duration start={run.runningAt} end={run.doneAt} running={run.status === `running`}/>
                <span className="wf-map-run-ago">{run.createdAt && formatAgo(now.value - run.createdAt)}</span>
              </a>
            </li>
          );
        })}
      </ul>
    </div>
  );
};

const FILTER_FROM = 8;

export const Promotions = ({ p }: { p: Pipeline, }) => {
  const [filter, setFilter] = useState(``);
  const input = useRef<HTMLInputElement>(null);
  const list = useRef<HTMLDivElement>(null);
  useEffect(() => (input.current ?? list.current?.querySelector<HTMLButtonElement>(`button:enabled`))?.focus(), []);
  const q = filter.trim().toLowerCase();
  const shown = p.promotions?.filter((promotion) => promotion.name.toLowerCase().includes(q)) ?? [];
  const n = p.promotions?.length ?? 0;
  return (
    <div role="menu" aria-label={`Promotions of ${p.name}`}>
      <div className="wf-map-menu-head">
        <span>Promote to</span>
        {n > FILTER_FROM && <span className="wf-map-menu-count">{n} promotions</span>}
      </div>
      {n > FILTER_FROM && (
        <input
          ref={input}
          type="text"
          className="form-control form-control-small wf-map-promotion-filter"
          placeholder="Filter promotions"
          aria-label="Filter promotions"
          value={filter}
          onInput={(e) => setFilter(e.currentTarget.value)}
          onKeyDown={(e) => {
            if (e.key === `Enter`) e.preventDefault();
            if (e.key === `Escape` && filter) {
              e.preventDefault();
              e.stopPropagation();
              setFilter(``);
            }
          }}
        />
      )}
      {!shown.length && <p className="wf-map-promotion-none">No promotion matches “{filter.trim()}”</p>}
      <div className="wf-map-promotion-list" ref={list}>
        {shown.map((promotion) => {
          const latest = promotion.events.reduce((a, e) => (!a || e.triggered_at > a.triggered_at ? e : a), null);
          const note = promotion.starting ? `Starting promotion…` : latest?.processed && latest.result === `FAILED` ? `Failed to promote` : null;
          const why = !promotion.can_promote && (promotion.deployment && !promotion.deployment.allowed
            ? promotion.deployment.message ?? `Blocked by the ${promotion.deployment.name} deployment target`
            : `You don't have permission to promote`);
          return (
            <button
              key={promotion.name}
              className="wf-map-promotion"
              role="menuitem"
              disabled={!promotion.can_promote || promotion.starting}
              title={why || `Promote ${p.name} to ${promotion.name}`}
              onClick={() => {
                popover.value = null;
                promoting.value = { pipeline: p, promotion };
              }}
            >
              <span className={`material-symbols-outlined wf-map-promotion-icon ${promotion.deployment ? (promotion.deployment.allowed ? `allowed` : `blocked`) : ``}`} aria-hidden="true">
                {promotion.deployment ? (promotion.deployment.allowed ? `lock_open` : `lock`) : `rocket_launch`}
              </span>
              <span className="wf-map-promotion-text">
                <Name className="wf-map-promotion-name">{promotion.name}</Name>
                {note && (
                  <span className={`wf-map-promotion-note ${latest?.result === `FAILED` ? `failed` : ``}`}>
                    {note}
                    {latest && !promotion.starting && (
                      <>
                        {` · `}
                        <TimeAgo at={latest.triggered_at}/>
                      </>
                    )}
                  </span>
                )}
                {why && <span className="wf-map-promotion-note blocked">{why}</span>}
              </span>
            </button>
          );
        })}
      </div>
    </div>
  );
};

const PromoteForm = ({ pipeline, promotion }: { pipeline: Pipeline, promotion: Promotion, }) => {
  const [values, setValues] = useState<Record<string, string>>(() => Object.fromEntries(promotion.parameters.map((p) => [p.name, p.default_value ?? ``])));
  const [error, setError] = useState<string | null>(null);
  const [sending, setSending] = useState(false);
  const pressedOnBackdrop = useRef(false);
  const close = () => {
    promoting.value = null;
  };

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === `Escape`) close();
    };
    document.addEventListener(`keydown`, onKey);
    return () => document.removeEventListener(`keydown`, onKey);
  }, []);

  const submit = async (e: Event) => {
    e.preventDefault();
    const missing = promotion.parameters.filter((p) => p.required && !values[p.name]?.trim()).map((p) => p.name);
    if (missing.length) return setError(`Fill in ${missing.join(`, `)} first.`);
    setSending(true);
    const sent = promotion.parameters.filter((p) => values[p.name] !== `` || !p.options.length).map((p): [string, string] => [p.name, values[p.name]]);
    const failure = await promote(pipeline, promotion, Object.fromEntries(sent));
    setSending(false);
    if (failure) setError(failure);
    else close();
  };

  return (
    <div
      className="wf-map-dialog-backdrop"
      onMouseDown={(e) => (pressedOnBackdrop.current = e.target === e.currentTarget)}
      onClick={(e) => {
        if (pressedOnBackdrop.current && e.target === e.currentTarget) close();
      }}
    >
      <form className="wf-map-dialog" role="dialog" aria-label={`Promote to ${promotion.name}`} onSubmit={(e) => void submit(e)}>
        <h3 className="wf-map-dialog-title">Promote to {promotion.name}?</h3>
        <p className="wf-map-dialog-from">From {pipeline.name}</p>
        {promotion.parameters.map((param) => {
          const id = `wf-map-param-${param.name}`;
          const set = (value: string) => setValues({ ...values, [param.name]: value });
          return (
            <div className="wf-map-dialog-field" key={param.name}>
              <div className="flex justify-between items-baseline">
                <label htmlFor={id} className="db f6 b mb1">
                  {param.name}
                </label>
                <small className="f7 gray">{param.required ? `required` : `optional`}</small>
              </div>
              {param.options.length ? (
                <select id={id} className="form-control form-control-small w-100" value={values[param.name]} onChange={(e) => set(e.currentTarget.value)}>
                  {!param.default_value && (
                    <option value="" disabled>
                      Select an option
                    </option>
                  )}
                  {[...new Set([param.default_value, ...param.options].filter(Boolean))].map((option) => (
                    <option key={option} value={option}>
                      {option}
                      {option === param.default_value ? ` (default)` : ``}
                    </option>
                  ))}
                </select>
              ) : (
                <input id={id} type="text" className="form-control form-control-small w-100" value={values[param.name]} onInput={(e) => set(e.currentTarget.value)}/>
              )}
              {param.description && <p className="f7 gray mt1 mb0">{param.description}</p>}
            </div>
          );
        })}
        {error && <p className="wf-map-dialog-error">{error}</p>}
        <div className="wf-map-dialog-actions">
          <button type="submit" className="btn btn-primary btn-small" disabled={sending}>
            {sending ? `Starting promotion…` : `Start promotion`}
          </button>
          <button type="button" className="btn btn-secondary btn-small" onClick={close}>
            Cancel
          </button>
        </div>
      </form>
    </div>
  );
};

export const PromoteDialog = () => {
  const target = promoting.value;
  return target ? <PromoteForm key={`${target.pipeline.id}/${target.promotion.name}`} pipeline={target.pipeline} promotion={target.promotion}/> : null;
};
