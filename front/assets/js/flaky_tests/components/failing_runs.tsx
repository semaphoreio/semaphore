import { useContext, useEffect, useState } from "preact/hooks";
import moment from "moment";
import * as util from "../../insights/util";
import * as stores from "../stores";
import * as toolbox from "js/toolbox";
import { Status } from "../types";
import { DisruptionOccurence } from "../types/tests";
import { FilteredURL } from "../network/request";
import { useLoad } from "../network/load";
import { ListLoading, State } from "./list_states";

interface Props {
  testId: string;
  query: string;
  onLoaded: (latest?: DisruptionOccurence) => void;
}

export const FailingRuns = ({ testId, query, onLoaded }: Props) => {
  const config = useContext(stores.Config.Context);
  const [size, setSize] = useState(20);

  const url = FilteredURL(config.flakyDisruptionOccurencesURL, query);
  url.searchParams.set(`test_id`, testId);
  url.searchParams.set(`page_size`, `${size}`);
  const { data, status, retry } = useLoad(url, (runs, headers) => ({
    runs: runs.map(DisruptionOccurence.fromJSON) as DisruptionOccurence[],
    total: parseInt(headers.get(`X-TOTAL-RESULTS`)) || 0,
  }));

  useEffect(() => {
    if (status !== Status.Loading) onLoaded(data?.runs[0]);
  }, [data, status]);

  if (!data) {
    return status === Status.Loading
      ? <ListLoading text="Loading the failing runs…"/>
      : <State icon="error" color="red" title="The failing runs didn't load" role="alert">
        <button type="button" className="btn btn-primary mt2" onClick={retry}>Try again</button>
      </State>;
  }

  const { runs, total } = data;
  if (runs.length === 0) {
    return (
      <State icon="check_circle" color="green" title="No failing runs">
        <p className="gray mb0">A run shows up here when the test passed and failed on the same commit.</p>
      </State>
    );
  }

  const commits = new Map<string, DisruptionOccurence[]>();
  runs.forEach((run) => {
    const commit = `${run.context} ${run.hash}`;
    commits.set(commit, [...(commits.get(commit) ?? []), run]);
  });

  return (
    <div className="flaky-card">
      <ul className="list pa0 ma0">
        {[...commits].map(([commit, failures]) => <Commit key={commit} runs={failures} partial={runs.length < total}/>)}
      </ul>
      <div className="flaky-foot">
        <span className="gray">{runs.length < total ? `${runs.length} of ${toolbox.Formatter.decimalThousands(total)} failures` : toolbox.Pluralize(runs.length, `failure`, `failures`)}</span>
        {status === Status.Error && <span className="red" role="alert">The next failures didn&apos;t load.</span>}
        {(runs.length < total || status !== Status.Loaded) &&
          <button type="button" className="flaky-button" aria-disabled={status === Status.Loading}
            onClick={() => { if (status === Status.Error) retry(); else if (status === Status.Loaded) setSize(size + 20); }}>
            {status === Status.Loading ? `Loading…` : status === Status.Error ? `Try again` : `Show more`}
          </button>}
      </div>
    </div>
  );
};

const Commit = ({ runs, partial }: { runs: DisruptionOccurence[], partial: boolean, }) => {
  const [open, setOpen] = useState(false);
  const { context, hash } = runs[0];
  const message = runs.find((run) => run.workflowName)?.workflowName.split(`\n`)[0];
  const people = [...new Set(runs.map((run) => run.requester).filter(Boolean))];

  return (
    <li className="flaky-commit">
      <div className="flex justify-between">
        <h3 className="f4 b ma0">{message || `Commit ${hash.slice(0, 7)}`}</h3>
        <span className="flaky-commit-count f5"><b>{runs.length}{partial && `+`}</b> <span className="gray">{runs.length === 1 && !partial ? `failure` : `failures`}</span></span>
      </div>
      <div className="flaky-commit-origin f5 gray">
        <span className="flaky-tag"><toolbox.MaterializeIcon name="fork_right" aria-hidden="true"/>{context}</span>
        <code title={hash}>{hash.slice(0, 7)}</code>
        {people.length > 0 && <span>by {people.join(`, `)}</span>}
      </div>
      <ul className="flaky-runs list pa0 ma0">
        {(open ? runs : runs.slice(0, 5)).map((run) => {
          const at = moment(run.timestamp);
          const time = at.format(at.year() === moment().year() ? `D MMM, HH:mm` : `D MMM YYYY, HH:mm`);
          return (
            <li key={run.runId} className="flaky-run">
              <span title={at.format(`D MMM YYYY, HH:mm:ss Z`)}>{time}</span>
              <span className="gray">{util.Formatter.dateDiff(run.timestamp, new Date())}</span>
              {run.url
                ? <a className="flaky-link" href={run.url} target="_blank" rel="noreferrer" aria-label={`Open the failed job of ${time}`}>Open job<toolbox.MaterializeIcon name="open_in_new" aria-hidden="true"/></a>
                : <span className="gray">Job not available</span>}
            </li>
          );
        })}
      </ul>
      {runs.length > 5 &&
        <button type="button" className="flaky-link f5" aria-expanded={open} onClick={() => setOpen(!open)}>{open ? `Show fewer` : `${runs.length - 5} more`}</button>}
    </li>
  );
};
