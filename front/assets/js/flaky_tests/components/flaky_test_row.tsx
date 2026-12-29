import { useState } from "preact/hooks";
import { Link } from "react-router-dom";
import moment from "moment";
import * as util from "../../insights/util";
import * as toolbox from "js/toolbox";
import { FlakyTestItem } from "../types/flaky_test_item";
import { LabelList } from "./label_list";
import { Resolve, Ticket } from "./actions";
import { Spark } from "./spark";

interface Props {
  item: FlakyTestItem;
  worst: number;
  onFilter: (key: string, value: string) => void;
  onResolved: (resolved: boolean) => void;
}

export const FlakyTestRow = ({ item, worst, onFilter, onResolved }: Props) => {
  const [labels, setLabels] = useState(item.labels);
  const [resolved, setResolved] = useState(item.resolved);
  const since = moment.utc(item.firstDisruptionAt);

  return (
    <li className={`flaky-row ${resolved ? `flaky-row-resolved` : ``}`}>
      <div className="flaky-count">
        <span className="f2 b">{toolbox.Formatter.decimalThousands(item.disruptions)}</span> <span className="f5 gray">{item.disruptions === 1 ? `failure` : `failures`}</span>
        <div className="flaky-damage"><div style={{ width: `${Math.max(2, item.disruptions / worst * 100)}%` }}></div></div>
        <div className="f6 gray">on {toolbox.Pluralize(item.disruptionHistory.filter((day) => day.count > 0).length, `day`, `days`)}</div>
      </div>

      <div className="flaky-name">
        <Link to={`${item.testId}${location.search}`} className="f4 b" title={item.testName}>{item.testName}</Link>
        <div className="f5 gray">
          {[[`group`, item.testGroup], [`suite`, item.testSuite], [`runner`, item.testRunner]].filter(([, value]) => value).map(([key, value]) => (
            <button key={key} type="button" className="flaky-origin" title={`Show only this ${key}`} onClick={() => onFilter(`test.${key}`, value)}>{value}</button>
          ))}
        </div>
        <LabelList testId={item.testId} labels={labels} setLabels={setLabels} onFilter={(label) => onFilter(`label`, label)}/>
      </div>

      <div className="flaky-history">
        <Spark history={item.disruptionHistory} color="#e53935" unit="failure"/>
      </div>

      <div className="flaky-when f5">
        <div>
          Last <a href={item.latestDisruptionJobUrl} target="_blank" rel="noreferrer"
            title={`Open the failed job: ${util.Formatter.dateTime(item.latestDisruptionTimestamp)}, commit ${item.latestDisruptionHash.slice(0, 7)}`}>
            {util.Formatter.dateDiff(item.latestDisruptionTimestamp, new Date())}
          </a>
        </div>
        <div className="gray">Since {since.format(since.year() === moment.utc().year() ? `D MMM` : `D MMM YYYY`)} ({toolbox.Pluralize(item.age, `day`, `days`)})</div>
      </div>

      <div className="flaky-actions">
        <Ticket item={item}/>
        <Resolve item={item} resolved={resolved} setResolved={(done) => { setResolved(done); onResolved(done); }}/>
      </div>
    </li>
  );
};
