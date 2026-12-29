import { useContext, useRef, useState } from "preact/hooks";
import { Link, useParams } from "react-router-dom";
import moment from "moment";
import * as util from "../../insights/util";
import * as stores from "../stores";
import * as components from "../components";
import * as toolbox from "js/toolbox";
import { Status } from "../types";
import { DisruptionOccurence, FlakyDetail } from "../types/tests";
import { FlakyTestItem } from "../types/flaky_test_item";
import { withValue } from "../filter_text";
import { FilteredURL } from "../network/request";
import { useLoad } from "../network/load";

export const FlakyTestDetails = () => {
  const { testId } = useParams();
  return <Details key={testId} testId={testId}/>;
};

const Details = ({ testId }: { testId: string, }) => {
  const config = useContext(stores.Config.Context);
  const [branch, setBranch] = useState(``);
  const [latest, setLatest] = useState<DisruptionOccurence | null>();
  const [labels, setLabels] = useState<string[]>();
  const [resolved, setResolved] = useState<boolean>();
  const heading = useRef<HTMLHeadingElement>(null);
  const query = branch && withValue(``, `git.branch`, branch);
  const countable = !query.includes(`*`);

  const detailsURL = (filter: string) => {
    const url = FilteredURL(config.flakyDetailsURL, filter);
    url.searchParams.set(`test_id`, testId);
    return url;
  };
  const all = useLoad(detailsURL(``), FlakyDetail.fromJSON);
  const ofBranch = useLoad(branch && countable ? detailsURL(query) : undefined, FlakyDetail.fromJSON);
  const shown = branch ? ofBranch : all;
  const numbers = shown.data ?? all.data;

  const itemURL = () => {
    const day = moment.utc(latest.timestamp);
    const commit = `@git.commit_sha:${latest.hash} @date.from:${day.format(`YYYY-MM-DD`)} @date.to:${day.add(1, `day`).format(`YYYY-MM-DD`)}`;
    const url = FilteredURL(config.flakyURL, withValue(commit, `test.name`, all.data?.name));
    url.searchParams.set(`page_size`, `1000`);
    return url;
  };
  const listed = useLoad(latest && all.status !== Status.Loading ? itemURL() : undefined, (tests) => (tests.map(FlakyTestItem.fromJSON) as FlakyTestItem[]).find((test) => test.testId === testId));
  const item = listed.data;

  const test = all.data;
  const name = test?.name || item?.testName;
  const naming = all.status === Status.Loading || latest === undefined || latest && listed.status === Status.Loading;
  const isResolved = resolved ?? item?.resolved;
  const branches = latest !== undefined && test?.availableContexts || [];

  const pickBranch = (picked: string) => {
    setBranch(picked);
    heading.current.scrollIntoView({ block: `nearest` });
  };

  return (
    <div className="bg-washed-gray mt4 pa3 pa4-l br3 ba b--black-075">
      <Link to={`..${location.search}`} className="flaky-link flaky-back">
        <toolbox.MaterializeIcon name="arrow_back" aria-hidden="true"/>Flaky tests
      </Link>

      <div className="flaky-card flaky-head">
        <div>
          <h1 className="f3 f2-m lh-title ma0">
            {name || (naming ? `Loading flaky test…` : `Flaky test`)}
            {isResolved && <span className="flaky-tag flaky-tag-resolved">Resolved</span>}
          </h1>
          <div className="f5 gray">
            {[test?.group || item?.testGroup, item?.testSuite, test?.runner || item?.testRunner, test?.file || item?.testFile].filter(Boolean).join(` · `)}
          </div>
          {test && <components.LabelList testId={testId} labels={labels ?? test.labels} setLabels={setLabels}/>}
        </div>

        <div className="flaky-actions">
          {latest?.url &&
            <a className="flaky-button flaky-button-main" href={latest.url} target="_blank" rel="noreferrer">
              <toolbox.MaterializeIcon name="open_in_new" aria-hidden="true"/>Latest failed job
            </a>}
          {item && <components.Ticket item={item}/>}
          {item && <components.Resolve item={item} resolved={isResolved} setResolved={setResolved}/>}
          {!item && listed.status === Status.Error && <button type="button" className="flaky-button" onClick={listed.retry}>Ticket and Resolve didn&apos;t load. Try again</button>}
          {!item && listed.status === Status.Loaded && <span className="self-center f5 gray">Ticket and Resolve are not available: the list of flaky tests doesn&apos;t have this test.</span>}
        </div>

        {(test || latest) &&
          <p className="flaky-summary">
            {test && (test.disruptionCount[0] > 0
              ? <><b>{toolbox.Pluralize(test.disruptionCount[0], `failure`, `failures`, toolbox.Formatter.decimalThousands)}</b> in the last 30 days. </>
              : <><b>No failure in the last 30 days.</b> </>)}
            {latest && <>Last <b title={util.Formatter.dateTime(latest.timestamp)}>{util.Formatter.dateDiff(latest.timestamp, new Date())}</b> on {latest.context}{item && `, first on ${moment(item.firstDisruptionAt).format(`D MMMM YYYY`)}`}. </>}
            {test?.hashes.length > 0 && `In all, it failed on ${toolbox.Pluralize(test.hashes.length, `commit`, `commits`)} across ${toolbox.Pluralize(test.contexts.length, `branch`, `branches`)}.`}
          </p>}
      </div>

      <div className="flaky-columns">
        <div>
          <div className="flaky-columns-head">
            <h2 ref={heading} className="f4 ma0">{branch ? `Failing runs on ${branch}` : `Failing runs`}, newest first</h2>
            {branches.length > 1 &&
              <div className="flaky-narrow">
                <components.Dropdown title="Branch" buttonClass={`flaky-control ${branch ? `flaky-control-on` : ``}`} button={<components.MenuButton icon="fork_right">{branch || `All branches`}</components.MenuButton>}>
                  {(close) => <components.BranchOptions branches={branches} branch={branch} onPick={(picked) => { pickBranch(picked); close(); }}/>}
                </components.Dropdown>
              </div>}
            <p className="f5 gray ma0">On each of these commits the test also passed, so the same code gave both results.</p>
          </div>
          <components.FailingRuns key={branch} testId={testId} query={query} onLoaded={(run) => setLatest((known) => branch && known ? known : run ?? null)}/>
        </div>

        <aside>
          <div className="flaky-card pa3">
            <h2 className="f4 mt0 mb2">{branch ? `Last 30 days on ${branch}` : `Last 30 days`}</h2>
            {!countable
              ? <p className="gray mb0">The numbers of this branch are not known.</p>
              : shown.status === Status.Error
                ? <p className="red mb0" role="alert">The numbers didn&apos;t load. <button type="button" className="flaky-link" onClick={shown.retry}>Try again</button></p>
                : numbers
                  ? <div className="flaky-list" aria-busy={shown.status === Status.Loading}><components.TestNumbers test={numbers} branch={branch}/></div>
                  : <p className="gray mb0">Loading…</p>}
          </div>

          {countable && numbers && shown.status !== Status.Error &&
            <div className="flaky-card flaky-list pa3" aria-busy={shown.status === Status.Loading}>
              {numbers.disruptionHistory.some(({ count }) => count > 0)
                ? <components.Chart title="Failures, 90 days" color="#E53935" unit="failure" tooltip="Failures" history={numbers.disruptionHistory}/>
                : <p className="gray mb0">No failures in the last 90 days.</p>}
            </div>}

          {branches.length > 1 &&
            <div className="flaky-card flaky-side-branches pa3">
              <h2 className="f4 mt0 mb2">Branches</h2>
              <components.BranchOptions branches={branches} branch={branch} onPick={pickBranch}/>
            </div>}
        </aside>
      </div>
    </div>
  );
};
