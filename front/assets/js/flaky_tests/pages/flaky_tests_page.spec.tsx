import "../spec_dom.js";
import { expect } from "chai";
import { describe, test, beforeEach, afterEach } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";
import * as stores from "../stores";
import { DefaultText } from "../filter_text";
import { testNumber } from "../spec_item";
import { FlakyTestsPage } from "./flaky_tests_page";

describe(`FlakyTestsPage`, () => {
  const originalFetch = globalThis.fetch;
  const root = document.createElement(`div`);
  const config = { baseURL: `/flaky_tests`, flakyURL: `/list`, flakyHistoryURL: `/new`, disruptionHistoryURL: `/failures`, filtersURL: `/filters`, webhookSettingsURL: `/webhook` } as stores.Config.State;
  let asked: string[], tests: ReturnType<typeof testNumber>[];

  beforeEach(() => {
    asked = [];
    tests = [testNumber(1), testNumber(2)];
    globalThis.fetch = (url: URL) => {
      if (url.pathname !== `/list`) return Promise.resolve(new Response(`[]`));

      const newest = url.searchParams.get(`sort_field`) === `age`;
      asked.push(`${decodeURIComponent(url.searchParams.get(`query`) ?? ``)} by ${url.searchParams.get(`sort_field`)} ${url.searchParams.get(`sort_dir`)}`);
      return Promise.resolve(new Response(JSON.stringify(newest ? [...tests].reverse() : tests), { headers: { "X-TOTAL-RESULTS": `2` } }));
    };
  });
  afterEach(() => { render(null, root); globalThis.fetch = originalFetch; location.search = ``; });

  const settle = () => act(() => new Promise((resolve) => setTimeout(resolve, 5)));
  const open = async (search: string) => {
    location.search = search;
    await act(() => render(<stores.Config.Context.Provider value={config}><FlakyTestsPage/></stores.Config.Context.Provider>, root));
    await settle();
  };
  const click = async (text: string) => {
    await act(() => [...root.querySelectorAll(`button`)].find(({ textContent }) => textContent === text).click());
    await settle();
  };
  const names = () => [...root.querySelectorAll(`.flaky-name > a`)].map(({ textContent }) => textContent);

  [
    { visit: `a new visit`, search: ``, query: DefaultText },
    { visit: `a link with a filter`, search: `?query=%40git.branch%3Amain`, query: `@git.branch:main` },
    { visit: `a link with an empty filter`, search: `?query=`, query: `` },
  ].forEach(({ visit, search, query }) => {
    test(`${visit} asks for “${query}”, the most failures first`, async () => {
      await open(search);
      expect(asked).to.deep.equal([`${query} by total_disruptions_count desc`]);
    });
  });

  [`@smoke`, `area:cart`, `"slow"`, `won't fix`, `db,web`].forEach((label) => {
    test(`shows the label ${label} as plain text, because no filter finds it`, async () => {
      tests = [{ ...testNumber(1), labels: [label, `slow`] }];
      await open(``);
      const buttons = () => [...root.querySelectorAll(`.flaky-label > button:not([aria-label])`)].map(({ textContent }) => textContent);
      expect(root.querySelector(`.flaky-labels`).textContent).to.include(label);
      expect(buttons()).to.deep.equal([`slow`]);
      await act(() => root.querySelector<HTMLElement>(`[title=Label]`).click());
      expect([...root.querySelectorAll(`.flaky-option`)].map(({ textContent }) => textContent)).to.deep.equal([`slow`]);
    });
  });

  test(`asks again when the filter changes`, async () => {
    await open(``);
    await click(`Resolved`);
    await click(`cart`);
    expect(asked.slice(1)).to.deep.equal([
      `@is.resolved:true @date.from:now-30d by total_disruptions_count desc`,
      `@test.group:cart @is.resolved:true @date.from:now-30d by total_disruptions_count desc`,
    ]);
  });

  test(`replaces the rows for a new order and keeps the order field`, async () => {
    await open(``);
    const order = root.querySelector<HTMLSelectElement>(`select`);
    await act(() => { order.value = `Newest`; order.dispatchEvent(new Event(`input`, { bubbles: true })); });
    await settle();
    expect(asked.slice(1)).to.deep.equal([`${DefaultText} by age desc`]);
    expect(names()).to.deep.equal([`Test 2`, `Test 1`]);
    expect(root.querySelector(`select`)).to.equal(order);
  });
});
