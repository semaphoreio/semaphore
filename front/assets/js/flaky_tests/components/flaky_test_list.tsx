import { useContext, useEffect, useState } from "preact/hooks";
import * as stores from "../stores";
import * as toolbox from "js/toolbox";
import { RequestStatus, Status } from "../types";
import { FlakyTestItem } from "../types/flaky_test_item";
import { FetchData } from "../network/request";
import { valueOf } from "../filter_text";
import { FlakyTestRow } from "./flaky_test_row";
import { ListEmpty, ListError, ListLoading } from "./list_states";

export const Sorts = [
  { name: `Most failures`, field: `total_disruptions_count`, dir: `desc`, hint: `the worst first` },
  { name: `Latest failure`, field: `latest_disruption_timestamp`, dir: `desc`, hint: `the latest failure first` },
  { name: `Newest`, field: `age`, dir: `desc`, hint: `the newest first` },
  { name: `Oldest`, field: `age`, dir: `asc`, hint: `the oldest first` },
  { name: `Name`, field: `test_name`, dir: `asc`, hint: `by name` },
];

interface Props {
  query: string;
  sort: typeof Sorts[number];
  onSort: (sort: typeof Sorts[number]) => void;
  onQuery: (query: string) => void;
  onFilter: (key: string, value: string) => void;
  onLabels: (labels: string[]) => void;
}

export const FlakyTestList = ({ query, sort, onSort, onQuery, onFilter, onLabels }: Props) => {
  const config = useContext(stores.Config.Context);
  const [tests, setTests] = useState<FlakyTestItem[]>([]);
  const [total, setTotal] = useState(0);
  const [totalPages, setTotalPages] = useState(0);
  const [request, setRequest] = useState({ page: 1 });
  const [status, setStatus] = useState(Status.Loading);

  useEffect(() => {
    let closed = false;
    setStatus(Status.Loading);

    const url = new URL(config.flakyURL, location.origin);
    if (query) url.searchParams.set(`query`, encodeURIComponent(query.replace(/\*/g, `%`)));
    url.searchParams.set(`sort_field`, sort.field);
    url.searchParams.set(`sort_dir`, sort.dir);
    url.searchParams.set(`page`, `${request.page}`);

    void FetchData<any>(url).then(({ status, body, headers }) => {
      if (closed) return;
      if (status !== RequestStatus.Success) return setStatus(Status.Error);

      const loaded = body.map(FlakyTestItem.fromJSON);
      setTests((shown) => [...shown, ...loaded.filter((test) => !shown.some(({ testId }) => testId === test.testId))]);
      setTotal(parseInt(headers.get(`X-TOTAL-RESULTS`)) || 0);
      setTotalPages(parseInt(headers.get(`X-TOTAL-PAGES`)) || 0);
      setStatus(Status.Loaded);
      onLabels(loaded.flatMap((test: FlakyTestItem) => test.labels));
    });

    return () => { closed = true; };
  }, [request]);

  if (tests.length === 0) {
    switch (status) {
      case Status.Loading: return <ListLoading/>;
      case Status.Error: return <ListError onRetry={() => setRequest({ ...request })}/>;
      default: return <ListEmpty query={query} onQuery={onQuery}/>;
    }
  }

  const resolved = valueOf(query, `is.resolved`);
  const kind = resolved === undefined ? `` : resolved === `true` ? `resolved ` : `open `;
  const worst = Math.max(...tests.map((test) => test.disruptions));

  return (
    <div>
      <div className="flex items-center justify-between mb2">
        <div>
          <span className="b">{toolbox.Pluralize(total, `${kind}flaky test`, `${kind}flaky tests`, toolbox.Formatter.decimalThousands)}</span>
          <span className="gray flaky-wide"> · {sort.hint}</span>
        </div>
        <select className="flaky-control" aria-label="Order of the tests" value={sort.name}
          onInput={(e) => onSort(Sorts.find(({ name }) => name === e.currentTarget.value))}>
          {Sorts.map(({ name }) => <option key={name} value={name}>{name}</option>)}
        </select>
      </div>

      <ul className="flaky-card list pa0 ma0">
        {tests.map((item) => <FlakyTestRow key={item.testId} item={item} worst={worst} onFilter={onFilter}/>)}
      </ul>

      {(request.page < totalPages || status === Status.Error) &&
        <div className="tc pt3">
          {status === Status.Error && <p className="red mb2" role="alert">The next tests didn&apos;t load.</p>}
          <button type="button" className="btn btn-secondary" disabled={status === Status.Loading}
            onClick={() => setRequest({ page: status === Status.Error ? request.page : request.page + 1 })}>
            {status === Status.Loading ? `Loading…` : status === Status.Error ? `Try again` : `Show ${Math.min(20, total - tests.length)} more`}
          </button>
        </div>}
    </div>
  );
};
