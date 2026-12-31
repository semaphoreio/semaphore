import "../spec_dom";
import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import bb, { Chart } from "billboard.js";
import { render } from "preact";
import { act } from "preact/test-utils";
import * as sinon from "sinon";
import { TopFlakyCharts } from "./top_flaky_charts";
import * as stores from "../stores";

const history = [3, 0, 2].map((count, i) => ({ day: `2026-11-0${i + 1}T00:00:00Z`, count }));

describe(`TopFlakyCharts`, () => {
  const originalFetch = globalThis.fetch;
  const config = { disruptionHistoryURL: `/disruptions`, flakyHistoryURL: `/new_tests` } as stores.Config.State;
  let root: HTMLElement, generate: sinon.SinonStub, asked: string[], broken: string;

  beforeEach(() => {
    asked = [];
    broken = ``;
    generate = sinon.stub(bb, `generate`).returns({ destroy: () => undefined } as unknown as Chart);
    root = document.body.appendChild(document.createElement(`div`));
    globalThis.fetch = (url: URL) => {
      asked.push(`${url.pathname} ${decodeURIComponent(url.searchParams.get(`query`))}`);
      return Promise.resolve(new Response(JSON.stringify(url.pathname === broken ? { message: `unavailable` } : history)));
    };
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    generate.restore();
    globalThis.fetch = originalFetch;
  });

  const load = async (query: string) => {
    await act(() => render(<stores.Config.Context.Provider value={config}><TopFlakyCharts query={query}/></stores.Config.Context.Provider>, root));
    await act(() => new Promise((resolve) => setTimeout(resolve, 5)));
  };
  const click = (name: string, idx = 0) => act(() => [...root.querySelectorAll(`button`)].filter((button) => button.textContent.startsWith(name))[idx].click());
  const drawn = () => generate.getCalls().map((call) => call.args[0].data.columns[1] as [string, ...number[]]);

  test(`starts as a thin line and opens both charts per day`, async () => {
    await load(`@git.branch:rel*`);
    expect(asked).to.deep.equal([`/disruptions @git.branch:rel%`, `/new_tests @git.branch:rel%`]);
    expect(root.querySelectorAll(`rect`).length).to.equal(4);
    expect(drawn()).to.deep.equal([]);

    void click(`Show charts`);
    expect(drawn()).to.deep.equal([[`Failures`, 3, 0, 2], [`New flaky tests`, 3, 0, 2]]);
  });

  test(`switches the failures to the running total and back`, async () => {
    await load(``);
    void click(`Show charts`);
    generate.resetHistory();

    void click(`Total`);
    void click(`Per day`);
    expect(drawn()).to.deep.equal([[`Failures`, 3, 3, 5], [`Failures`, 3, 0, 2]]);
  });

  test(`shows one chart when the other one does not load`, async () => {
    broken = `/disruptions`;
    await load(``);
    expect(root.querySelector(`[role=alert]`).textContent).to.equal(`didn't load`);
    void click(`Show charts`);
    expect(drawn()).to.deep.equal([[`New flaky tests`, 3, 0, 2]]);
  });
});
