import DOMPurify from "dompurify";
import { Fragment } from "preact";
import { useEffect } from "preact/hooks";
import { Pipeline, paramsOf, plural } from "./model";
import { groupOf } from "./layout";
import { PromotionRuns, Promotions } from "./promote";
import { popover, workflow } from "./store";

const PipelineError = ({ p }: { p: Pipeline, }) => (
  <div className="wf-map-error-detail" role="dialog" aria-label={`Why ${p.name} failed to start`}>
    <div dangerouslySetInnerHTML={{ __html: DOMPurify.sanitize(p.errorHtml) }}/>
    {p.initJob && (
      <a className="wf-map-error-log" href={p.initJob.url}>
        See the initialization log
      </a>
    )}
  </div>
);

const LEAVE_MS = 200;

export const Popover = () => {
  const open = popover.value;
  const p = open && workflow.value?.pipelineById.get(open.id);
  const isParams = open?.kind === `params`;

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== `Escape`) return;
      if (isParams) e.stopPropagation();
      if (!open.hover) [...document.querySelectorAll<HTMLElement>(`[data-popover-trigger][aria-expanded="true"]`)].pop()?.focus();
      popover.value = open.under ?? null;
    };
    const onDown = (e: Event) => {
      const el = e.target as Element;
      if (el.closest?.(`[data-popover-trigger]`)) return;
      const menu = el.closest?.(`.wf-map-menu`);
      if (!menu) popover.value = null;
      else if (open.under && !menu.querySelector(`.wf-map-params-dialog`)) popover.value = open.under;
    };
    if (isParams && !open.hover) document.querySelector<HTMLElement>(`.wf-map-params-dialog`)?.focus();
    document.addEventListener(`pointerdown`, onDown);
    document.addEventListener(`keydown`, onKey, isParams);
    return () => {
      document.removeEventListener(`pointerdown`, onDown);
      document.removeEventListener(`keydown`, onKey, isParams);
    };
  }, [open?.kind, open?.id, open?.by, open?.hover]);

  useEffect(() => {
    if (!open?.hover) return;
    let leaving = 0;
    const onOver = (e: Event) => {
      const el = e.target as Element;
      if (el.closest?.(`[data-popover-trigger][aria-expanded="true"]`) || el.closest?.(`.wf-map-menu`)?.querySelector(`.wf-map-params-dialog`)) {
        window.clearTimeout(leaving);
        leaving = 0;
      } else leaving ||= window.setTimeout(() => (popover.value = open.under ?? null), LEAVE_MS);
    };
    document.addEventListener(`pointerover`, onOver);
    return () => {
      window.clearTimeout(leaving);
      document.removeEventListener(`pointerover`, onOver);
    };
  }, [open?.by, open?.hover]);

  const runs = isParams ? open.under : open;
  const group = runs?.kind === `runs` && workflow.value?.pipelines.map(groupOf).find((g) => g?.id === runs.id);
  const runsStyle = () => {
    const width = Math.min(456, window.innerWidth - 32);
    const b = runs.beside;
    const side = !b ? null : b.right + 8 + width <= window.innerWidth - 16 ? b.right + 8 : b.left - 8 - width >= 16 ? b.left - 8 - width : null;
    const top = Math.max(16, Math.min(side === null ? runs.y : b.top, window.innerHeight - 336));
    return { width, left: side ?? Math.min(runs.x, window.innerWidth - width - 16), top, maxHeight: window.innerHeight - top - 16 };
  };
  const params = p ? paramsOf(p) : [];
  const has = p && (open.kind === `promote` ? p.promotions?.length : isParams ? params.length : p.errorHtml);
  const style = () => {
    const width = Math.min(open.kind === `promote` ? 340 : 480, window.innerWidth - 32);
    const left = Math.min(open.x, window.innerWidth - width - 16);
    if (open.y > window.innerHeight - 336 && open.above > window.innerHeight - open.y) return { width, left, bottom: window.innerHeight - open.above, maxHeight: open.above - 16 };
    const top = open.kind === `promote` ? Math.min(open.y, window.innerHeight * 0.4) : Math.max(16, Math.min(open.y, window.innerHeight - 336));
    return { width, left, top, maxHeight: window.innerHeight - top - 16 };
  };
  return (
    <>
      {group && (
        <div className="wf-map-menu" key={group.id} style={runsStyle()}>
          <PromotionRuns promotion={group.promotion}/>
        </div>
      )}
      {has && (
        <div className="wf-map-menu" key={`${open.kind}:${p.id}`} style={style()}>
          {open.kind === `promote` ? (
            <Promotions p={p}/>
          ) : isParams ? (
            <div className="wf-map-params-dialog" role="dialog" aria-label={`Parameters of ${p.name}`} tabIndex={-1}>
              <div className="wf-map-menu-head">{plural(params.length, `parameter`)}</div>
              <dl className="wf-map-params-table">
                {params.map((v) => (
                  <Fragment key={v.name}>
                    <dt>{v.name}</dt>
                    <dd>{v.value}</dd>
                  </Fragment>
                ))}
              </dl>
            </div>
          ) : (
            <PipelineError p={p}/>
          )}
        </div>
      )}
    </>
  );
};
