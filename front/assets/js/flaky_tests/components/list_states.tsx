import moment from "moment";
import { ComponentChildren } from "preact";
import * as toolbox from "js/toolbox";
import { parse, valueOf, withValue } from "../filter_text";

export const State = ({ icon, color, title, children, role }: { icon: string, color: string, title: string, children: ComponentChildren, role?: `alert`, }) => (
  <div className="flaky-card flaky-state" role={role}>
    <toolbox.MaterializeIcon name={icon} className={`f2 ${color}`} aria-hidden="true"/>
    <h3 className="f3 mb1">{title}</h3>
    {children}
  </div>
);

export const ListLoading = ({ text }: { text: string, }) => (
  <div className="flaky-card" aria-busy="true">
    <div className="flex items-center pa3 gray" role="status">
      <toolbox.Asset path="images/spinner-2.svg" width="20" height="20"/>
      <span className="ml1">{text}</span>
    </div>
    {[1, 2, 3, 4, 5].map((row) => (
      <div key={row} className="flaky-skeleton" aria-hidden="true"><span></span><span></span><span></span></div>
    ))}
  </div>
);

export const ListError = ({ onRetry }: { onRetry: () => void, }) => (
  <State icon="error" color="red" title="The list didn't load" role="alert">
    <p className="gray">Your filters are kept. Try again, or choose a shorter period.</p>
    <button type="button" className="btn btn-primary" onClick={onRetry}>Try again</button>
  </State>
);

export const ListEmpty = ({ query, onQuery }: { query: string, onQuery: (query: string) => void, }) => {
  const always = [`is.resolved`, `date.from`, `date.to`];
  const from = valueOf(query, `date.from`) ?? `now-30d`;
  const days = Number(from.match(/^now-(\d+)d$/)?.[1] ?? moment.utc().diff(moment.utc(from, `YYYY-MM-DD`), `days`));
  const longest = days >= 90 && !valueOf(query, `date.to`);

  if (!parse(query).some(({ key }) => !always.includes(key))) {
    return (
      <State icon="check_circle" color="green" title={valueOf(query, `is.resolved`) === `true` ? `No resolved tests in this period` : `No flaky tests in this period`}>
        <p className="gray mb0">
          A test shows up here when it passes and fails on the same commit.
          {` `}<a href="https://docs.semaphoreci.com/using-semaphore/tests/test-reports" target="_blank" rel="noreferrer">Set up test reports</a> if this project doesn&apos;t send them yet.
        </p>
      </State>
    );
  }

  return (
    <State icon="filter_alt_off" color="gray" title="No test matches these filters">
      <p className="gray">Nothing flaky matches all of them in this period.</p>
      <div className="flaky-buttons justify-center">
        <button type="button" className="btn btn-primary" onClick={() => onQuery(always.reduceRight((text, key) => withValue(text, key, valueOf(query, key)), ``))}>Clear filters</button>
        {!longest && <button type="button" className="btn btn-secondary" onClick={() => onQuery(withValue(withValue(query, `date.to`), `date.from`, `now-90d`))}>Look at the last 90 days</button>}
      </div>
    </State>
  );
};
