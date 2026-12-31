import "../spec_dom.js";
import { expect } from "chai";
import { describe, test, beforeEach, afterEach } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";
import { FlakyTestList, Sorts } from "./flaky_test_list";
import { DefaultText } from "../filter_text";
import { testNumber } from "../spec_item";

describe(`FlakyTestList`, () => {
  const originalFetch = globalThis.fetch;
  const root = document.createElement(`div`);
  let asked: URL[], queries: string[], labels: string[], broken: boolean, equal: boolean, resolved: string[], held: Promise<void>;

  beforeEach(() => { asked = []; queries = []; labels = []; broken = false; equal = false; resolved = []; held = undefined; });
  afterEach(() => { render(null, root); globalThis.fetch = originalFetch; });

  const open = async (total: number, query = DefaultText) => {
    globalThis.fetch = async (url: URL, options?: RequestInit) => {
      if (options?.method === `POST`) {
        if (broken) return new Response(``, { status: 500 });
        const [id, action] = url.pathname.split(`/`).slice(-2);
        resolved = action === `resolve` ? [...resolved, id] : resolved.filter((other) => other !== id);
        return new Response(`{}`);
      }
      asked.push(url);
      const open = Array.from({ length: total }, (_, id) => testNumber(id)).filter(({ test_id }) => !resolved.includes(test_id));
      if (equal && asked.length % 2 === 0) open.reverse();
      const tests = open.slice(0, Number(url.searchParams.get(`page_size`)));
      const answer = new Response(JSON.stringify(broken ? { message: `unavailable` } : tests), { headers: { "X-TOTAL-RESULTS": `${open.length}` } });
      await held;
      return answer;
    };
    await act(() => render(<FlakyTestList query={query} sort={Sorts[0]} onSort={() => undefined} onQuery={(text) => queries.push(text)} onFilter={() => undefined} onLabels={(names) => labels.push(...names)}/>, root));
    await settle();
  };
  const settle = () => act(() => new Promise((resolve) => setTimeout(resolve, 5)));
  const button = (text: string) => [...root.querySelectorAll(`button`)].find((element) => element.textContent.includes(text));
  const click = async (text: string) => { await act(() => button(text).click()); await settle(); };
  const press = async (row: number) => { await act(() => root.querySelectorAll<HTMLElement>(`li .flaky-actions > button`)[row].click()); await settle(); };
  const rows = () => root.querySelectorAll(`li`).length;

  test(`shows every page of tests, the last one too`, async () => {
    await open(45);
    expect(rows()).to.equal(20);
    await click(`Show more`);
    expect(rows()).to.equal(40);
    await click(`Show more`);
    expect(rows()).to.equal(45);
    expect(button(`Show`)).to.equal(undefined);
    expect(asked.map((url) => url.searchParams.get(`page_size`))).to.deep.equal([`20`, `40`, `60`]);
  });

  test(`shows the tests that move up when others are resolved`, async () => {
    await open(45);
    await press(0);
    await press(1);
    await press(1);
    await press(2);
    expect(root.textContent).to.include(`43 open flaky tests`);
    await click(`Show more`);
    await click(`Show more`);
    expect(rows()).to.equal(45);
    expect(root.textContent).to.include(`43 open flaky tests`);
    expect(button(`Show`)).to.equal(undefined);
  });

  test(`shows tests that failed equally often, whatever their order in each answer`, async () => {
    equal = true;
    await open(65);
    await click(`Show more`);
    expect(rows()).to.equal(60);
    await click(`Show more`);
    expect(rows()).to.equal(65);
    expect(button(`Show`)).to.equal(undefined);
  });

  test(`skips no test when one is resolved before trying again`, async () => {
    await open(45);
    broken = true;
    await click(`Show more`);
    broken = false;
    await press(0);
    await click(`Try again`);
    await click(`Show more`);
    expect(rows()).to.equal(45);
  });

  test(`skips no test when one is resolved while the next ones load`, async () => {
    await open(45);
    let release: () => void;
    held = new Promise((resolve) => { release = resolve; });
    await act(() => button(`Show more`).click());
    await press(0);
    expect(rows()).to.equal(20);
    release();
    await settle();
    await click(`Show more`);
    expect(rows()).to.equal(45);
  });

  test(`counts a test once when Resolve is pressed twice`, async () => {
    await open(3);
    await act(() => { button(`Resolve`).click(); });
    await act(() => { button(`Resolve`).click(); });
    await settle();
    expect(resolved.length).to.equal(1);
    expect(root.textContent).to.include(`2 open flaky tests`);
  });

  test(`keeps a test open when it could not be resolved`, async () => {
    await open(3);
    broken = true;
    await press(0);
    expect(root.textContent).to.include(`3 open flaky tests`);
    expect(button(`Undo`)).to.equal(undefined);
    expect(button(`Resolve`).disabled).to.equal(false);
  });

  test(`has no button when one page holds all tests`, async () => {
    await open(20);
    expect(rows()).to.equal(20);
    expect(button(`Show`)).to.equal(undefined);
    expect([...new Set(labels)]).to.deep.equal([`slow`]);
  });

  test(`says that the list did not load and tries again`, async () => {
    broken = true;
    await open(3);
    expect(root.querySelector(`[role=alert]`).textContent).to.include(`The list didn't load`);
    broken = false;
    await click(`Try again`);
    expect(rows()).to.equal(3);
  });

  test(`keeps the tests it has when the next page does not load`, async () => {
    await open(30);
    broken = true;
    await click(`Show more`);
    expect(rows()).to.equal(20);
    broken = false;
    await click(`Try again`);
    expect(rows()).to.equal(30);
    expect(asked.map((url) => url.searchParams.get(`page_size`))).to.deep.equal([`20`, `40`, `40`]);
  });

  test(`starts from the first tests again after a new order did not load`, async () => {
    await open(45);
    await click(`Show more`);
    broken = true;
    await act(() => { root.querySelector(`select`).dispatchEvent(new Event(`input`, { bubbles: true })); });
    await settle();
    expect(rows()).to.equal(40);
    broken = false;
    await click(`Try again`);
    expect(rows()).to.equal(20);
  });

  test(`sends every wildcard of the filter`, async () => {
    await open(1, `@test.name:*cart*`);
    expect(decodeURIComponent(asked[0].searchParams.get(`query`))).to.equal(`@test.name:%cart%`);
  });

  test(`offers to clear the filters when no test matches`, async () => {
    await open(0, `@label:slow @is.resolved:false @date.from:now-7d`);
    expect(root.textContent).to.include(`No test matches these filters`);
    await click(`Clear filters`);
    await click(`Look at the last 90 days`);
    expect(queries).to.deep.equal([`@is.resolved:false @date.from:now-7d`, `@date.from:now-90d @label:slow @is.resolved:false`]);
  });

  [`now-90d`, `now-120d`, `2020-06-01`].forEach((from) => {
    test(`does not offer the last 90 days when it shows them already, from ${from}`, async () => {
      await open(0, `@label:slow @date.from:${from}`);
      expect(button(`Clear filters`)).to.not.equal(undefined);
      expect(button(`Look at the last 90 days`)).to.equal(undefined);
    });
  });

  test(`shows the first failure in local time`, async () => {
    const zone = process.env.TZ;
    process.env.TZ = `America/Los_Angeles`;
    try {
      await open(1);
      expect(root.querySelector(`.flaky-when`).textContent).to.include(`Since 19 Nov`);
    } finally {
      process.env.TZ = zone;
    }
  });

  test(`says that the period has no flaky tests`, async () => {
    await open(0);
    expect(root.textContent).to.include(`No flaky tests in this period`);
  });
});
