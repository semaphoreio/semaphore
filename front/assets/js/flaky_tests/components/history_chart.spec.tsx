import "../spec_dom";
import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import bb, { Chart } from "billboard.js";
import moment from "moment";
import { render } from "preact";
import { act } from "preact/test-utils";
import * as sinon from "sinon";
import { HistoryChart } from "./history_chart";
import { HistoryItem } from "../types/flaky_test_item";

const daysOf = (month: string, countPerDay: number): HistoryItem[] =>
  Array.from({ length: moment.utc(month).daysInMonth() }, (_, i) => ({
    day: moment.utc(month).add(i, `days`).format() as unknown as Date,
    count: countPerDay,
  }));

describe(`HistoryChart`, () => {
  let root: HTMLElement;
  let clock: sinon.SinonFakeTimers;
  let generate: sinon.SinonStub;

  beforeEach(() => {
    root = document.body.appendChild(document.createElement(`div`));
    generate = sinon.stub(bb, `generate`).returns({ destroy: () => undefined } as unknown as Chart);
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    generate.restore();
    clock.restore();
  });

  const draw = (now: string, history: HistoryItem[], cummulative: boolean) => {
    clock = sinon.useFakeTimers({ now: new Date(now), toFake: [`Date`] });
    void act(() => {
      render(<HistoryChart history={history} cummulative={cummulative} color="#E53935" tooltipTitle="Broken builds" tickTitle="fail"/>, root);
    });
    const options = generate.lastCall.args[0];
    const [dates, counts] = options.data.columns;
    return { dates: dates.slice(1), counts: counts.slice(1), max: options.axis.y.max };
  };

  test(`daily view of the current month has no value after today`, () => {
    const history = daysOf(`2026-12-01`, 2);
    const { dates, counts } = draw(`2026-12-29T10:00:00Z`, history, false);

    expect(dates).to.deep.equal(history.map(i => i.day));
    expect(counts).to.deep.equal([...Array(29).fill(2), null, null]);
  });

  test(`cumulative view of the current month stops at today's sum`, () => {
    const history = daysOf(`2026-12-01`, 2);
    const { dates, counts, max } = draw(`2026-12-29T10:00:00Z`, history, true);

    expect(dates).to.deep.equal(history.map(i => i.day));
    expect(counts).to.deep.equal([...Array.from({ length: 29 }, (_, i) => (i + 1) * 2), null, null]);
    expect(max).to.equal(60);
  });

  [false, true].forEach((cummulative) => {
    const view = cummulative ? `cumulative` : `daily`;
    const allDays = (length: number) => Array.from({ length }, (_, i) => cummulative ? i + 1 : 1);

    test(`${view} view of a past month has a value on every day`, () => {
      expect(draw(`2026-12-29T10:00:00Z`, daysOf(`2026-11-01`, 1), cummulative).counts).to.deep.equal(allDays(30));
    });

    test(`${view} view on the last day of the month has a value on every day`, () => {
      expect(draw(`2026-12-31T23:59:59Z`, daysOf(`2026-12-01`, 1), cummulative).counts).to.deep.equal(allDays(31));
    });

    test(`${view} view takes today from UTC, like the days`, () => {
      const history = daysOf(`2026-12-01`, 1);

      expect(draw(`2026-12-29T23:59:59Z`, history, cummulative).counts.indexOf(null)).to.equal(29);
      clock.restore();
      render(null, root);
      expect(draw(`2026-12-30T00:00:00Z`, history, cummulative).counts.indexOf(null)).to.equal(30);
    });

    test(`${view} view keeps today when its timestamp is later than the browser's clock`, () => {
      const history = [{ day: `2026-12-29T10:00:05Z` as unknown as Date, count: 1 }];

      expect(draw(`2026-12-29T10:00:00Z`, history, cummulative).counts).to.deep.equal([1]);
    });
  });
});
