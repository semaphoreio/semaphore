import { useEffect, useRef, useState } from "preact/hooks";
import * as toolbox from "js/toolbox";
import { Names, ignoredPart, parse, valueOf, withValue } from "../filter_text";
import { periodName } from "../period";
import { ComposeBox } from "./compose_box";
import { BranchMenu, LabelMenu, PeriodMenu } from "./filter_menus";
import { NameSearch } from "./name_search";
import { Notification } from "./notification";
import { SavedFilters } from "./saved_filters";

interface Props {
  query: string;
  onQuery: (query: string) => void;
  labels: string[];
}

export const FilterBar = ({ query, onQuery, labels }: Props) => {
  const filtersButton = useRef<HTMLButtonElement>(null);
  const filters = useRef<HTMLDivElement>(null);
  const [sheet, setSheet] = useState(false);
  const [typing, setTyping] = useState(false);
  const [typed, setTyped] = useState(query);
  const [notified, setNotified] = useState(false);

  useEffect(() => setTyped(query), [query]);
  useEffect(() => {
    if (sheet) filters.current.querySelector<HTMLElement>(`button`).focus();
  }, [sheet]);

  const closeSheet = () => {
    setSheet(false);
    filtersButton.current.focus();
  };

  const resolved = valueOf(query, `is.resolved`);
  const status = resolved === undefined ? `All` : resolved === `true` ? `Resolved` : `Open`;
  const tokens = parse(query);
  const branch = valueOf(query, `git.branch`);
  const chosen = tokens.filter(({ key }) => key === `label`).map(({ value }) => value);
  const others = Object.keys(Names)
    .filter((key) => ![`is.resolved`, `date.from`, `date.to`, `git.branch`, `label`, `test.name`].includes(key))
    .map((key) => ({ key, values: tokens.filter((token) => token.key === key).map(({ value }) => value) }))
    .filter(({ values }) => values.length > 0);
  const count = (branch ? 1 : 0) + (chosen.length ? 1 : 0) + others.length;
  const ignored = ignoredPart(query);

  return (
    <div className="mb3">
      <div className="flaky-phone">
        <div className="flex">
          <NameSearch query={query} onQuery={onQuery}/>
          <button ref={filtersButton} type="button" className={`flaky-control ml2 ${count ? `flaky-control-on` : ``}`} aria-haspopup="dialog" aria-expanded={sheet} onClick={() => setSheet(true)}>
            <toolbox.MaterializeIcon name="tune" aria-hidden="true"/>Filters{count > 0 && ` · ${count}`}
          </button>
        </div>
        <p className="flaky-note f5 gray mt2 mb0">{[status, periodName(valueOf(query, `date.from`), valueOf(query, `date.to`)), branch, ...chosen].filter(Boolean).join(` · `)}</p>
      </div>

      {sheet && <div className="flaky-backdrop" onClick={closeSheet}></div>}
      <div ref={filters} className={`flaky-filters ${sheet ? `flaky-sheet` : ``}`} role={sheet ? `dialog` : `group`} aria-label="Filters"
        onKeyDown={(e) => { if (sheet && e.key === `Escape`) closeSheet(); }}>
        <div className="flaky-phone">
          <div className="flex items-center justify-between">
            <span className="f3 b">Filters</span>
            <button type="button" className="flaky-button" aria-label="Close the filters" onClick={closeSheet}><toolbox.MaterializeIcon name="close" aria-hidden="true"/></button>
          </div>
        </div>
        <div className="flaky-status" role="group" aria-label="Status">
          {[{ name: `Open`, value: `false` }, { name: `Resolved`, value: `true` }, { name: `All`, value: `` }].map(({ name, value }) => (
            <button key={name} type="button" aria-pressed={name === status} onClick={() => onQuery(withValue(query, `is.resolved`, value))}>{name}</button>
          ))}
        </div>
        <PeriodMenu query={query} onQuery={onQuery}/>
        <BranchMenu query={query} onQuery={onQuery}/>
        <LabelMenu query={query} onQuery={onQuery} labels={labels}/>
        <div className="flaky-wide flex-auto"><NameSearch query={query} onQuery={onQuery}/></div>
        <SavedFilters query={query} onQuery={onQuery}/>
        <button type="button" className={`flaky-control ${typing ? `flaky-control-on` : ``}`} title="Type the filter" aria-expanded={typing} onClick={() => { setTyping(!typing); setSheet(false); }}>
          <toolbox.MaterializeIcon name="code" aria-hidden="true"/><span className="flaky-phone">Type the filter</span>
        </button>
        <toolbox.Popover placement="bottom-end"
          anchor={
            <button type="button" className={`flaky-control ${notified ? `flaky-control-on` : ``}`} title="Notification settings">
              <toolbox.MaterializeIcon name={notified ? `notifications_active` : `notifications`} aria-hidden="true"/><span className="flaky-phone">Notifications</span>
            </button>
          }
          content={({ setVisible }) => <Notification whenDone={() => setVisible(false)} signal={notified} setSignal={setNotified}/>}
        />
        <div className="flaky-phone"><button type="button" className="btn btn-primary w-100" onClick={closeSheet}>Show tests</button></div>
      </div>

      {typing &&
        <div className="flaky-card flex pa3 mt2">
          <ComposeBox query={typed} onQueryChange={setTyped} onSubmit={() => onQuery(typed.trim())}/>
          <button type="button" className="btn btn-primary ml2" onClick={() => onQuery(typed.trim())}>Apply</button>
        </div>}

      {others.length > 0 &&
        <div className="flaky-chips">
          <span className="gray">Also set:</span>
          {others.map(({ key, values }) => (
            <span key={key} className="flaky-label bg-white">
              {Names[key]}: {values.join(`, `)}
              <button type="button" aria-label={`Remove ${Names[key]}`} onClick={() => onQuery(withValue(query, key))}><toolbox.MaterializeIcon name="close" aria-hidden="true"/></button>
            </span>
          ))}
        </div>}

      {ignored && <p className="flaky-note f5 gray mt2 mb0">This part of the filter has no effect: <span className="code">{ignored}</span></p>}
    </div>
  );
};
