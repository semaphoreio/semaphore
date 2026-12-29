import { useContext, useEffect, useState } from "preact/hooks";
import * as stores from "../stores";
import * as toolbox from "js/toolbox";
import { FetchData, FilteredURL } from "../network/request";
import { HistoryItem } from "../types/flaky_test_item";
import { HistoryChart } from "./history_chart";
import { Spark } from "./spark";

const Charts = [
  { title: `Failures per day`, url: `disruptionHistoryURL`, color: `#E53935`, unit: `failure`, tooltip: `Failures` },
  { title: `New flaky tests`, url: `flakyHistoryURL`, color: `#5122A5`, unit: `test`, tooltip: `New flaky tests` },
] as const;

export const TopFlakyCharts = ({ query }: { query: string, }) => {
  const config = useContext(stores.Config.Context);
  const [open, setOpen] = useState(false);
  const [histories, setHistories] = useState<{ [url: string]: HistoryItem[] | `failed`, }>({});

  useEffect(() => {
    let closed = false;
    setHistories({});
    Charts.forEach(({ url }) => {
      void FetchData<HistoryItem>(FilteredURL(config[url], query)).then(({ body }) => {
        if (!closed) setHistories((loaded) => ({ ...loaded, [url]: body ?? `failed` }));
      });
    });

    return () => { closed = true; };
  }, [query]);

  return (
    <div className="flaky-card mb3">
      <div className="flaky-trend">
        {Charts.map(({ title, url, color, unit }, idx) => {
          const history = histories[url];
          return (
            <div key={url} className={`flaky-trend-item ${idx > 0 ? `flaky-wide` : ``}`}>
              <span className="f5">{title}</span>
              {history === `failed` && <span className="f5 red" role="alert">didn&apos;t load</span>}
              {!history && <span className="f5 gray">loading…</span>}
              {history && history !== `failed` && <Spark history={history} color={color} unit={unit}/>}
            </div>
          );
        })}
        <button type="button" className="flaky-link f5 flex items-center" aria-expanded={open} onClick={() => setOpen(!open)}>
          {open ? `Hide charts` : `Show charts`}<toolbox.MaterializeIcon name={open ? `expand_less` : `expand_more`} aria-hidden="true"/>
        </button>
      </div>

      {open &&
        <div className="flaky-charts">
          {Charts.map((chart) => <Chart key={chart.url} {...chart} history={histories[chart.url]}/>)}
          <p className="f6 gray mb0">The charts follow the period, branch, label and test filters. They count open and resolved tests together.</p>
        </div>}
    </div>
  );
};

interface ChartProps {
  title: string;
  color: string;
  unit: string;
  tooltip: string;
  history?: HistoryItem[] | `failed`;
}

export const Chart = ({ title, color, unit, tooltip, history }: ChartProps) => {
  const [total, setTotal] = useState(false);

  return (
    <div>
      <div className="flex items-center justify-between mb2">
        <span className="b">{total ? `${tooltip}, running total` : title}</span>
        <div className="flaky-status" role="group" aria-label={`${title}: view`}>
          <button type="button" aria-pressed={!total} onClick={() => setTotal(false)}>Per day</button>
          <button type="button" aria-pressed={total} onClick={() => setTotal(true)}>Total</button>
        </div>
      </div>
      <div className="flaky-chart">
        {history === `failed` && <p className="red tc">The chart didn&apos;t load.</p>}
        {!history && <p className="gray tc">Loading…</p>}
        {history && history !== `failed` && <HistoryChart history={history} cummulative={total} color={color} tooltipTitle={tooltip} tickTitle={unit}/>}
      </div>
    </div>
  );
};
