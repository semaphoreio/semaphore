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

export const Popover = () => {
  const open = popover.value;
  const p = open && workflow.value?.pipelineById.get(open.id);

  useEffect(() => {
    if (!open) return;
    const close = (e: Event) => {
      const escape = e instanceof KeyboardEvent && e.key === `Escape`;
      const outside = e instanceof KeyboardEvent ? escape : !(e.target as Element).closest?.(`.wf-map-menu, [data-popover-trigger]`);
      if (escape) document.querySelector<HTMLElement>(`[data-popover-trigger][aria-expanded="true"]`)?.focus();
      if (outside) popover.value = null;
    };
    if (open.kind === `params`) document.querySelector<HTMLElement>(`.wf-map-params-dialog`)?.focus();
    document.addEventListener(`pointerdown`, close);
    document.addEventListener(`keydown`, close);
    return () => {
      document.removeEventListener(`pointerdown`, close);
      document.removeEventListener(`keydown`, close);
    };
  }, [open?.kind, open?.id]);

  const group = open?.kind === `runs` && workflow.value?.pipelines.map(groupOf).find((g) => g?.id === open.id);
  if (group) {
    const width = Math.min(440, window.innerWidth - 32);
    const b = open.beside;
    const side = !b ? null : b.right + 8 + width <= window.innerWidth - 16 ? b.right + 8 : b.left - 8 - width >= 16 ? b.left - 8 - width : null;
    const top = Math.max(16, Math.min(side === null ? open.y : b.top, window.innerHeight - 336));
    return (
      <div className="wf-map-menu" style={{ width, left: side ?? Math.min(open.x, window.innerWidth - width - 16), top, maxHeight: window.innerHeight - top - 16 }}>
        <PromotionRuns key={group.id} promotion={group.promotion}/>
      </div>
    );
  }
  const params = p ? paramsOf(p) : [];
  if (!p || (open.kind === `promote` ? !p.promotions?.length : open.kind === `params` ? !params.length : !p.errorHtml)) return null;
  const width = Math.min(open.kind === `promote` ? 340 : 480, window.innerWidth - 32);
  const top = open.kind === `promote` ? Math.min(open.y, window.innerHeight * 0.4) : Math.max(16, Math.min(open.y, window.innerHeight - 336));
  return (
    <div className="wf-map-menu" style={{ width, left: Math.min(open.x, window.innerWidth - width - 16), top, maxHeight: window.innerHeight - top - 16 }}>
      {open.kind === `promote` ? (
        <Promotions key={p.id} p={p}/>
      ) : open.kind === `params` ? (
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
  );
};
