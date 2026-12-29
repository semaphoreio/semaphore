import moment from "moment";
import * as toolbox from "js/toolbox";
import { HistoryItem } from "../types/flaky_test_item";

export const Spark = ({ history, color, unit }: { history: HistoryItem[], color: string, unit: string, }) => {
  const max = Math.max(1, ...history.map((item) => item.count));
  const day = (item?: HistoryItem) => item ? moment.utc(item.day).format(`D MMM`) : ``;

  return (
    <div className="flaky-spark">
      <svg viewBox={`0 0 ${Math.max(1, history.length)} ${max}`} preserveAspectRatio="none" role="img" aria-label={`${unit}s per day, ${day(history[0])} to ${day(history[history.length - 1])}`}>
        {history.map((item, idx) => item.count > 0 &&
          <rect key={idx} x={idx + 0.08} y={max - item.count} width={0.84} height={item.count} fill={color}>
            <title>{`${day(item)}: ${toolbox.Pluralize(item.count, unit, `${unit}s`)}`}</title>
          </rect>
        )}
      </svg>
      <div className="flaky-spark-days">
        <span>{day(history[0])}</span>
        <span>{day(history[history.length - 1])}</span>
      </div>
    </div>
  );
};
