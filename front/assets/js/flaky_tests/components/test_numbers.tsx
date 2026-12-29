import * as toolbox from "js/toolbox";
import { FlakyDetail } from "../types/tests";

export const TestNumbers = ({ test, branch }: { test: FlakyDetail, branch: string, }) => {
  const count = toolbox.Formatter.decimalThousands;
  const [runs, runsBefore] = test.totalCounts;
  const [failures, failuresBefore] = test.disruptionCount;

  const runsUnknown = branch && runs === 0;

  if (!branch && runs === 0 && failures === 0) {
    return <p className="gray mb0">No runs in the last 30 days. The test was not run, or it was renamed or removed.</p>;
  }

  const before = runs === 0 ? `` : runsBefore === 0 ? `no runs in the 30 days before` : undefined;
  const percent = (value: number) => `${value.toFixed(2)}%`;
  const duration = toolbox.Formatter.formatTestDuration;

  return (
    <>
      <dl className="flaky-numbers">
        {[
          { name: `Runs`, value: count(runs), was: before ?? `${count(runsBefore)} in the 30 days before` },
          { name: `Failures`, value: count(failures), was: `${failuresBefore ? count(failuresBefore) : `none`} in the 30 days before` },
          { name: `Pass rate`, value: runs ? percent(test.passRates[0]) : `–`, was: before ?? `${percent(test.passRates[1])} before` },
          { name: `Duration (p95)`, value: runs ? duration(test.p95Durations[0]) : `–`, was: before ?? `${duration(test.p95Durations[1])} before` },
        ].filter(({ name }) => !runsUnknown || name === `Failures`).map(({ name, value, was }) => (
          <div key={name}>
            <dt>{name}</dt>
            <dd className="b">{value}</dd>
            {was && <dd className="f6 gray">{was}</dd>}
          </div>
        ))}
      </dl>
      <p className="f6 gray mt2 mb0">
        Failures are those on commits where the test also passed, today included. {runsUnknown ? `The runs of this branch are not known.` : `The other numbers count every run up to yesterday.`}
      </p>
    </>
  );
};
