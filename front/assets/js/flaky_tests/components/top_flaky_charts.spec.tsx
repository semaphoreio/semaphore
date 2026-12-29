import "../spec_dom";
import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import bb, { Chart } from "billboard.js";
import { render } from "preact";
import { act } from "preact/test-utils";
import * as sinon from "sinon";
import { TopFlakyCharts } from "./top_flaky_charts";
import * as stores from "../stores";
import { Status } from "../types";
import { HistoryItem } from "../types/flaky_test_item";

const history = [3, 0, 2].map((count, i) => ({ day: `2026-11-0${i + 1}T00:00:00Z` as unknown as Date, count })) as HistoryItem[];

describe(`TopFlakyCharts`, () => {
  let root: HTMLElement;
  let generate: sinon.SinonStub;

  beforeEach(() => {
    generate = sinon.stub(bb, `generate`).returns({ destroy: () => undefined } as unknown as Chart);
    root = document.body.appendChild(document.createElement(`div`));
    const state = {
      ...stores.FlakyTest.EmptyState,
      flakyHistory: history,
      flakyHistoryStatus: Status.Loaded,
      disruptionHistory: history,
      disruptionHistoryStatus: Status.Loaded,
    };
    void act(() => {
      render(
        <stores.FlakyTest.Context.Provider value={{ state, dispatch: () => undefined, query: ``, setQuery: () => undefined }}>
          <TopFlakyCharts/>
        </stores.FlakyTest.Context.Provider>, root);
    });
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    generate.restore();
  });

  const drawn = () => generate.getCalls().map((call) => call.args[0].data.columns[1] as [string, ...number[]]);

  test(`opens both charts per day`, () => {
    expect(drawn()).to.deep.equal([[`New flaky tests`, 3, 0, 2], [`Broken builds`, 3, 0, 2]]);
  });

  test(`switches the disruptions to the running total and back`, () => {
    const icons = Array.from(root.querySelectorAll<HTMLElement>(`.material-symbols-outlined`));
    generate.resetHistory();

    void act(() => icons[3].click());
    void act(() => icons[2].click());

    expect(drawn()).to.deep.equal([[`Broken builds`, 3, 3, 5], [`Broken builds`, 3, 0, 2]]);
  });
});
