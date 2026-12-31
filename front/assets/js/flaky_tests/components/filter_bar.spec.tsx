import "../spec_dom.js";
import { expect } from "chai";
import { describe, test, beforeEach, afterEach } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";
import * as stores from "../stores";
import { DefaultText } from "../filter_text";
import { FilterBar } from "./filter_bar";

describe(`FilterBar`, () => {
  const originalFetch = globalThis.fetch;
  const root = document.createElement(`div`);
  const config = { baseURL: `/projects/shop/flaky_tests`, filtersURL: `/filters`, createFilterURL: `/filters`, updateFilterURL: `/filters`, removeFilterURL: `/filters`, webhookSettingsURL: `/webhook_settings` } as stores.Config.State;
  let queries: string[], sent: string[];

  beforeEach(() => {
    queries = [];
    sent = [];
    document.body.append(root);
    globalThis.fetch = (url: URL, options?: RequestInit) => {
      if (options?.method && options.method !== `GET`) sent.push(`${options.method} ${url.pathname}${url.search} ${options.body as string}`);
      const answer = url.pathname.endsWith(`/filtered_branches`) ? [{ name: `pull-request-24`, type: `pull-request` }, { name: `release/2.4`, type: `branch` }, { name: `fix/release`, type: `branch` }, { name: `release`, type: `branch` }, { name: `refs/tags/v2.4.1`, type: `tag` }, { name: `refs/tags/v2.4`, type: `tag` }]
        .filter(({ name, type }) => name.includes(url.searchParams.get(`name_contains`)) && url.searchParams.getAll(`types[]`).includes(type))
        : options?.method === `POST` ? { id: `f2`, name: `Payments`, value: `@label:payments` }
          : [{ id: `f1`, name: `Main branch`, value: `@git.branch:main` }];
      return Promise.resolve(new Response(JSON.stringify(url.pathname === `/webhook_settings` ? {} : answer)));
    };
  });
  afterEach(() => { render(null, root); root.remove(); globalThis.fetch = originalFetch; });

  const settle = (time = 5) => act(() => new Promise((resolve) => setTimeout(resolve, time)));
  const open = async (query: string) => {
    await act(() => render(<stores.Config.Context.Provider value={config}><FilterBar query={query} onQuery={(text) => queries.push(text)} labels={[`payments`, `slow`]}/></stores.Config.Context.Provider>, root));
    await settle();
  };
  const click = async (name: string) => {
    const button = [...root.querySelectorAll<HTMLElement>(`button, label`)].find((element) => [element.title, element.getAttribute(`aria-label`), element.textContent].includes(name));
    await act(() => button.click());
    await settle();
  };
  const type = async (label: string, value: string) => {
    const input = root.querySelector<HTMLInputElement>(`input[aria-label="${label}"]`);
    await act(() => { input.value = value; input.dispatchEvent(new Event(`input`, { bubbles: true })); });
  };
  const pressed = () => root.querySelector(`[aria-pressed=true]`).textContent;

  [
    { query: DefaultText, status: `Open` },
    { query: `@git.branch:main`, status: `All` },
    { query: `@is.resolved:true`, status: `Resolved` },
    { query: `@is.resolved: true`, status: `Open` },
    { query: `loose @test.name:Exact @test.name:"other" @x:y`, status: `All` },
  ].forEach(({ query, status }) => {
    test(`shows ${query} as ${status} and leaves it as it is`, async () => {
      await open(query);
      await settle(600);
      expect(pressed()).to.equal(status);
      expect(queries).to.deep.equal([]);
    });
  });

  test(`changes only the status`, async () => {
    await open(`@metric.age:>30 @is.resolved:false`);
    await click(`Resolved`);
    await click(`All`);
    expect(queries).to.deep.equal([`@is.resolved:true @metric.age:>30`, `@metric.age:>30`]);
  });

  test(`changes only the period`, async () => {
    await open(`@label:slow @date.from:2026-11-01 @date.to:2026-12-01`);
    await click(`Period`);
    await click(`Last 7 days`);
    expect(queries).to.deep.equal([`@date.from:now-7d @label:slow`]);
  });

  test(`takes the last of the chosen days in`, async () => {
    await open(`@label:slow`);
    await click(`Period`);
    for (const [index, day] of [`2026-11-01`, `2026-11-30`].entries()) {
      const input = root.querySelectorAll<HTMLInputElement>(`input[type=date]`)[index];
      await act(() => { input.value = day; input.dispatchEvent(new Event(`input`, { bubbles: true })); });
    }
    await act(() => { root.querySelector(`.flaky-panel form`).dispatchEvent(new Event(`submit`, { bubbles: true, cancelable: true })); });
    expect(queries).to.deep.equal([`@date.from:2026-11-01 @date.to:2026-12-01 @label:slow`]);
  });

  test(`closes a menu with Escape and goes back to its button`, async () => {
    await open(DefaultText);
    await click(`Period`);
    await act(() => { root.querySelector(`.flaky-panel`).dispatchEvent(new KeyboardEvent(`keydown`, { key: `Escape`, bubbles: true })); });
    expect(root.querySelector(`.flaky-panel`)).to.equal(null);
    expect((document.activeElement as HTMLElement).title).to.equal(`Period`);
  });

  test(`finds a branch by a part of its name`, async () => {
    await open(DefaultText);
    await click(`Branch`);
    await type(`Find a branch`, `2.4`);
    await settle(300);
    await click(`release/2.4`);
    expect(queries).to.deep.equal([`@git.branch:"release/2.4" ${DefaultText}`]);
  });

  test(`offers branches and tags, and no pull requests`, async () => {
    await open(DefaultText);
    await click(`Branch`);
    expect([...root.querySelectorAll(`.flaky-options button`)].map(({ textContent }) => textContent)).to.deep.equal([`release/2.4`, `fix/release`, `release`, `refs/tags/v2.4.1`, `refs/tags/v2.4`]);
  });

  [
    { typed: `release`, branch: `release` },
    { typed: `fix`, branch: `"fix/release"` },
    { typed: `v2.4`, branch: `"refs/tags/v2.4"` },
    { typed: `gone`, branch: `gone` },
  ].forEach(({ typed, branch }) => {
    test(`Enter after “${typed}” picks ${branch}`, async () => {
      await open(DefaultText);
      await click(`Branch`);
      await type(`Find a branch`, typed);
      await settle(300);
      await act(() => { root.querySelector(`.flaky-panel form`).dispatchEvent(new Event(`submit`, { bubbles: true, cancelable: true })); });
      expect(queries).to.deep.equal([`@git.branch:${branch} ${DefaultText}`]);
    });
  });

  test(`adds a label to the ones already chosen`, async () => {
    await open(`@label:slow @date.from:now-7d`);
    await click(`Label`);
    await click(`payments`);
    expect(queries).to.deep.equal([`@label:slow @label:payments @date.from:now-7d`]);
  });

  [
    { typed: `payments`, accepted: true },
    { typed: `@smoke`, accepted: false },
    { typed: `area:cart`, accepted: false },
    { typed: `won't fix`, accepted: false },
    { typed: `db,web`, accepted: true },
  ].forEach(({ typed, accepted }) => {
    test(`${accepted ? `accepts` : `refuses`} ${typed} typed as a label`, async () => {
      await open(`@date.from:now-7d`);
      await click(`Label`);
      await type(`Another label`, typed);
      expect(root.querySelector<HTMLInputElement>(`input[aria-label="Another label"]`).checkValidity()).to.equal(accepted);
    });
  });

  test(`replaces a choice between labels, which finds nothing next to another label`, async () => {
    await open(`@label:db,web @date.from:now-7d`);
    await click(`Label`);
    await click(`payments`);
    expect(queries).to.deep.equal([`@label:payments @date.from:now-7d`]);
  });

  test(`finds tests by a part of their name once the typing stops`, async () => {
    await open(DefaultText);
    await type(`Find a test by name`, `cart`);
    await type(`Find a test by name`, `cart total`);
    await settle(600);
    expect(queries).to.deep.equal([`@test.name:"*cart total*" ${DefaultText}`]);
  });

  test(`names and removes a filter that has no control`, async () => {
    await open(`@metric.age:>30 @metric.age:<90 @label:slow`);
    expect(root.textContent).to.include(`Age in days: >30, <90`);
    await click(`Remove Age in days`);
    expect(queries).to.deep.equal([`@label:slow`]);
  });

  test(`says which part of the filter has no effect`, async () => {
    await open(`checkout @label:slow`);
    expect(root.textContent).to.include(`This part of the filter has no effect: checkout`);
  });

  test(`picks and saves filters`, async () => {
    await open(`@label:payments`);
    await click(`Saved filters`);
    const name = root.querySelector<HTMLInputElement>(`#saved-filter-name`);
    await act(() => { name.value = `Payments`; name.dispatchEvent(new Event(`input`, { bubbles: true })); });
    await click(`Save as new`);
    expect(sent).to.deep.equal([`POST /filters {"filter":{"name":"Payments","value":"@label:payments"}}`]);
    await click(`Main branch@git.branch:main`);
    expect(queries).to.deep.equal([`@git.branch:main`]);
  });
});
