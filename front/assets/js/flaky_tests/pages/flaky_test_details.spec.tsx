import "../spec_dom.js";
import { expect } from "chai";
import { describe, test, beforeEach, afterEach } from "mocha";
import bb, { Chart } from "billboard.js";
import { render } from "preact";
import { act } from "preact/test-utils";
import * as sinon from "sinon";
import * as stores from "../stores";
import { testNumber } from "../spec_item";
import { FlakyTestDetails } from "./flaky_test_details";

interface Run { context: string, hash: string, timestamp: string, run_id: string, requester: string, workflow_name: string, url: string, }

const runsOf = (context: string, hash: string, count: number, day: string): Run[] => Array.from({ length: count }, (_, i) => ({
  context, hash, timestamp: `2026-12-${day}T${23 - i % 24}:00:00Z`, run_id: `${hash}-${i}`, requester: i % 2 ? `Marko` : `Ana`, workflow_name: `Change ${hash}\n\nMore about it`, url: `/jobs/${hash}-${i}`,
}));

describe(`FlakyTestDetails`, () => {
  const originalFetch = globalThis.fetch;
  const originalScroll = Element.prototype.scrollIntoView;
  const root = document.createElement(`div`);
  const config = { baseURL: `/flaky_tests`, flakyURL: `/list`, flakyDetailsURL: `/details`, flakyDisruptionOccurencesURL: `/runs` } as stores.Config.State;
  let listed: { [key: string]: unknown, }[], asked: string[], broken: string[], late: { [request: string]: Promise<void>, }, runs: Run[], details: { [key: string]: unknown, }, generate: sinon.SinonStub;

  beforeEach(() => {
    asked = [];
    broken = [];
    late = {};
    listed = [testNumber(2), { ...testNumber(1), test_suite: `unit` }];
    runs = [...runsOf(`main`, `aaaaaaaaaa`, 7, `17`), ...runsOf(`dev`, `bbbbbbbbbb`, 2, `16`)];
    details = {
      id: `t1`, name: `Applies a coupon`, group: `cart`, file: `cart_spec.rb`, runner: `rspec`, labels: [`slow`], contexts: [`main`, `dev`], hashes: [`aaaaaaaaaa`, `bbbbbbbbbb`], available_contexts: [`main`, `dev`],
      disruptions_count: [9, 0], total_counts: [120, 100], pass_rates: [92.5, 100], p95_durations: [1500, 90], disruption_history: [{ day: `2026-12-17T00:00:00Z`, count: 7 }],
    };
    generate = sinon.stub(bb, `generate`).returns({ destroy: () => undefined } as unknown as Chart);
    Element.prototype.scrollIntoView = () => undefined;
    globalThis.fetch = (url: URL, options?: RequestInit) => {
      const query = decodeURIComponent(url.searchParams.get(`query`) ?? ``);
      asked.push([options?.method, url.pathname, query, url.searchParams.get(`page_size`)].filter(Boolean).join(` `));
      if (broken.includes(url.pathname)) return Promise.resolve(new Response(`{"message":"unavailable"}`, { status: 400 }));

      const branch = query.match(/@git\.branch:"?([^"\s]+)/)?.[1];
      const found = runs.filter(({ context }) => !branch || context.replace(`@`, `%`) === branch);
      switch (url.pathname) {
        case `/details`: return (late[branch ?? `all`] ?? Promise.resolve()).then(() => new Response(JSON.stringify(branch ? { ...details, disruptions_count: [found.length, 0] } : details)));
        case `/runs`: return (late.runs ?? Promise.resolve()).then(() => new Response(JSON.stringify(found.slice(0, Number(url.searchParams.get(`page_size`)))), { headers: { "X-TOTAL-RESULTS": `${found.length}` } }));
        case `/list`: return Promise.resolve(new Response(JSON.stringify(listed)));
        default: return Promise.resolve(new Response(`{}`));
      }
    };
  });
  afterEach(() => {
    render(null, root);
    generate.restore();
    Element.prototype.scrollIntoView = originalScroll;
    globalThis.fetch = originalFetch;
    location.search = ``;
    location.pathname = ``;
  });

  const settle = async () => {
    await act(() => new Promise((resolve) => setTimeout(resolve, 5)));
    await act(() => new Promise((resolve) => setTimeout(resolve, 5)));
  };
  const open = async () => {
    await act(() => render(<stores.Config.Context.Provider value={config}><FlakyTestDetails/></stores.Config.Context.Provider>, root));
    await settle();
  };
  const click = async (text: string, within = ``) => {
    await act(() => [...root.querySelectorAll<HTMLElement>(`${within} button`)].find(({ textContent }) => textContent.includes(text)).click());
    await settle();
  };
  const text = (selector: string) => root.querySelector(selector)?.textContent;
  const commits = () => [...root.querySelectorAll(`.flaky-commit`)].map((commit) => `${commit.querySelector(`h3`).textContent}: ${commit.querySelector(`.flaky-commit-count`).textContent}, ${commit.querySelectorAll(`.flaky-run`).length} shown`);

  test(`groups the failing runs by commit and opens a long one`, async () => {
    await open();
    expect(commits()).to.deep.equal([`Change aaaaaaaaaa: 7 failures, 5 shown`, `Change bbbbbbbbbb: 2 failures, 2 shown`]);
    expect(text(`.flaky-commit-origin`)).to.include(`main`).and.include(`aaaaaaa`).and.include(`by Ana, Marko`);
    expect(root.querySelector(`.flaky-run a`).getAttribute(`href`)).to.equal(`/jobs/aaaaaaaaaa-0`);

    await click(`2 more`);
    expect(commits()[0]).to.equal(`Change aaaaaaaaaa: 7 failures, 7 shown`);
  });

  test(`keeps the same commit on two branches apart`, async () => {
    runs = [...runsOf(`main`, `aaaaaaaaaa`, 1, `17`), ...runsOf(`dev`, `aaaaaaaaaa`, 1, `16`)];
    await open();
    expect(commits().length).to.equal(2);
  });

  test(`shows every failure, 20 more each time`, async () => {
    runs = runsOf(`main`, `aaaaaaaaaa`, 45, `17`);
    await open();
    expect(text(`.flaky-foot`)).to.equal(`20 of 45 failuresShow more`);
    expect(commits()).to.deep.equal([`Change aaaaaaaaaa: 20+ failures, 5 shown`]);
    await click(`Show more`);
    await click(`Show more`);
    expect(text(`.flaky-foot`)).to.equal(`45 failures`);
    expect(commits()).to.deep.equal([`Change aaaaaaaaaa: 45 failures, 5 shown`]);
    expect(asked.filter((request) => request.startsWith(`/runs`))).to.deep.equal([`/runs 20`, `/runs 40`, `/runs 60`]);
  });

  test(`counts a commit of one loaded failure as more than one when others may follow`, async () => {
    runs = [...runsOf(`main`, `aaaaaaaaaa`, 19, `17`), ...runsOf(`dev`, `bbbbbbbbbb`, 2, `16`)];
    await open();
    expect(commits()[1]).to.equal(`Change bbbbbbbbbb: 1+ failures, 1 shown`);
  });

  test(`waits for the name before it looks for ticket and state`, async () => {
    let answer: () => void;
    late = { all: new Promise((resolve) => { answer = resolve; }) };
    await open();
    expect(asked.some((request) => request.startsWith(`/list`))).to.equal(false);
    answer();
    await settle();
    expect(asked.filter((request) => request.startsWith(`/list`)).length).to.equal(1);
  });

  test(`offers the branches once the latest failure of all is known`, async () => {
    let answer: () => void;
    late = { runs: new Promise((resolve) => { answer = resolve; }) };
    await open();
    expect(root.querySelector(`.flaky-side-branches`)).to.equal(null);
    answer();
    await settle();
    expect(root.querySelectorAll(`.flaky-side-branches button`).length).to.equal(3);
  });

  test(`keeps the rows when the next failures don't load`, async () => {
    runs = runsOf(`main`, `aaaaaaaaaa`, 45, `17`);
    await open();
    broken = [`/runs`];
    await click(`Show more`);
    expect(text(`.flaky-foot`)).to.include(`20 of 45 failures`).and.include(`didn't load`);
    broken = [];
    await click(`Try again`);
    expect(text(`.flaky-foot`)).to.include(`40 of 45 failures`);
  });

  test(`shows a failure whose job is gone`, async () => {
    runs = [{ ...runs[0], workflow_name: ``, requester: ``, url: `` }];
    await open();
    expect(commits()).to.deep.equal([`Commit aaaaaaa: 1 failure, 1 shown`]);
    expect(text(`.flaky-run`)).to.include(`Job not available`);
    expect(root.querySelector(`.flaky-button-main`)).to.equal(null);
  });

  test(`finds ticket, state and suite by name, commit and day of the latest failure`, async () => {
    await open();
    expect(asked).to.include(`/list @test.name:"Applies a coupon" @git.commit_sha:aaaaaaaaaa @date.from:2026-12-17 @date.to:2026-12-18 1000`);
    expect(root.querySelector(`.flaky-button-main`).getAttribute(`href`)).to.equal(`/jobs/aaaaaaaaaa-0`);
    expect(text(`.flaky-head`)).to.include(`cart · unit · rspec · cart_spec.rb`);
    expect(text(`.flaky-summary`)).to.include(`9 failures in the last 30 days.`).and.include(`on main, first on 20 November 2026.`).and.include(`In all, it failed on 2 commits across 2 branches.`);

    await click(`Resolve`);
    expect(asked).to.include(`POST /flaky_tests/t1/resolve`);
    expect(text(`h1`)).to.equal(`Applies a couponResolved`);
    await click(`Undo`);
    expect(text(`h1`)).to.equal(`Applies a coupon`);
  });

  test(`takes the name from the list when the details have none`, async () => {
    details = { ...details, name: ``, group: ``, runner: ``, file: ``, disruptions_count: [0, 0], total_counts: [0, 0], pass_rates: [0, 0], p95_durations: [0, 0], disruption_history: [{ day: `2026-12-17T00:00:00Z`, count: 0 }] };
    await open();
    expect(text(`h1`)).to.equal(`Test 1`);
    expect(asked).to.include(`/list @git.commit_sha:aaaaaaaaaa @date.from:2026-12-17 @date.to:2026-12-18 1000`);
    expect(text(`.flaky-summary`)).to.include(`No failure in the last 30 days.`);
    expect(text(`aside`)).to.include(`No runs in the last 30 days.`).and.include(`No failures in the last 90 days.`);
    expect(generate.called).to.equal(false);
  });

  test(`shows runs and numbers of one branch, the head still speaks of all`, async () => {
    await open();
    await click(`dev`, `.flaky-side-branches`);
    expect(asked.slice(-2).sort()).to.deep.equal([`/details @git.branch:dev`, `/runs @git.branch:dev 20`]);
    expect(commits()).to.deep.equal([`Change bbbbbbbbbb: 2 failures, 2 shown`]);
    expect(text(`.flaky-numbers`)).to.include(`Failures2none in the 30 days before`);
    expect(text(`.flaky-summary`)).to.include(`9 failures`).and.include(`on main`);
    expect(root.querySelector(`.flaky-button-main`).getAttribute(`href`)).to.equal(`/jobs/aaaaaaaaaa-0`);

    await click(`All branches`, `.flaky-side-branches`);
    expect(commits().length).to.equal(2);
    expect(text(`.flaky-numbers`)).to.include(`Failures9`);
  });

  test(`says so when the list doesn't have the test`, async () => {
    listed = [testNumber(2)];
    await open();
    expect(text(`.flaky-summary`)).to.include(`Ticket and Resolve are not available`);
    expect([...root.querySelectorAll(`.flaky-actions button`)].length).to.equal(0);
  });

  test(`starts afresh when the address changes to another test`, async () => {
    await open();
    await click(`dev`, `.flaky-side-branches`);
    await click(`Resolve`);
    expect(text(`h1`)).to.include(`Resolved`);

    location.pathname = `/t2`;
    await open();
    expect(text(`h1`)).to.equal(`Applies a coupon`);
    expect(text(`.flaky-columns-head h2`)).to.equal(`Failing runs, newest first`);
    await click(`Resolve`);
    expect(asked.filter((request) => request.startsWith(`POST`))).to.deep.equal([`POST /flaky_tests/t1/resolve`, `POST /flaky_tests/t2/resolve`]);
  });

  test(`says that the runs of a branch are not known when the service counts none`, async () => {
    details = { ...details, total_counts: [0, 0], pass_rates: [0, 0], p95_durations: [0, 0] };
    await open();
    await click(`dev`, `.flaky-side-branches`);
    expect([...root.querySelectorAll(`.flaky-numbers > div`)].map(({ textContent }) => textContent)).to.deep.equal([`Failures2none in the 30 days before`]);
    expect(text(`aside`)).to.include(`The runs of this branch are not known.`);

    runs = runsOf(`main`, `aaaaaaaaaa`, 7, `17`);
    await click(`All branches`, `.flaky-side-branches`);
    await click(`dev`, `.flaky-side-branches`);
    expect(text(`.flaky-numbers`)).to.equal(`Failures0none in the 30 days before`);
    expect(text(`aside`)).to.include(`The runs of this branch are not known.`).and.not.include(`No runs`);
  });

  test(`shows no numbers for a branch whose name the filter can't hold`, async () => {
    runs = [...runs, ...runsOf(`user@feature`, `cccccccccc`, 2, `15`)];
    details = { ...details, available_contexts: [`main`, `user@feature`] };
    await open();
    await click(`user@feature`, `.flaky-side-branches`);
    expect(commits()).to.deep.equal([`Change cccccccccc: 2 failures, 2 shown`]);
    expect(text(`aside`)).to.include(`The numbers of this branch are not known.`).and.not.include(`No failures`);
    expect(root.querySelector(`.flaky-numbers`)).to.equal(null);
    expect(asked.filter((request) => request.startsWith(`/details`))).to.deep.equal([`/details`]);

    await click(`main`, `.flaky-side-branches`);
    expect(text(`.flaky-numbers`)).to.include(`Failures7none`);
  });

  test(`shows the first failure in local time, as the runs`, async () => {
    const zone = process.env.TZ;
    process.env.TZ = `America/Los_Angeles`;
    try {
      await open();
      expect(text(`.flaky-summary`)).to.include(`first on 19 November 2026`);
    } finally {
      process.env.TZ = zone;
    }
  });

  test(`keeps the numbers of the picked branch when another one answers late`, async () => {
    let answer: () => void;
    late = { dev: new Promise((resolve) => { answer = resolve; }) };
    await open();
    await click(`dev`, `.flaky-side-branches`);
    await click(`main`, `.flaky-side-branches`);
    answer();
    await settle();
    expect(text(`.flaky-numbers`)).to.include(`Failures7none`);
  });

  test(`has no branch choice for a test on one branch`, async () => {
    details = { ...details, available_contexts: [`main`] };
    await open();
    expect(root.querySelector(`.flaky-side-branches`)).to.equal(null);
    expect(root.querySelector(`.flaky-narrow`)).to.equal(null);
  });

  [
    { name: `with runs in both periods`, change: {}, rows: [`Runs120100 in the 30 days before`, `Failures9none in the 30 days before`, `Pass rate92.50%100.00% before`, `Duration (p95)1.50s90ms before`] },
    { name: `without runs before`, change: { total_counts: [120, 0], pass_rates: [92.5, 0], p95_durations: [1500, 0] }, rows: [`Runs120no runs in the 30 days before`, `Failures9none in the 30 days before`, `Pass rate92.50%no runs in the 30 days before`, `Duration (p95)1.50sno runs in the 30 days before`] },
    { name: `with the first run today`, change: { total_counts: [0, 0], pass_rates: [0, 0], p95_durations: [0, 0] }, rows: [`Runs0`, `Failures9none in the 30 days before`, `Pass rate–`, `Duration (p95)–`] },
  ].forEach(({ name, change, rows }) => {
    test(`shows the numbers ${name}`, async () => {
      details = { ...details, ...change };
      await open();
      expect([...root.querySelectorAll(`.flaky-numbers > div`)].map(({ textContent }) => textContent)).to.deep.equal(rows);
    });
  });

  test(`offers a search among many branches`, async () => {
    details = { ...details, available_contexts: Array.from({ length: 12 }, (_, i) => `fix/${i}`) };
    await open();
    const search = root.querySelector<HTMLInputElement>(`.flaky-side-branches input`);
    await act(() => { search.value = `FIX/11`; search.dispatchEvent(new Event(`input`, { bubbles: true })); });
    expect([...root.querySelectorAll(`.flaky-side-branches button`)].map(({ textContent }) => textContent)).to.deep.equal([`fix/11`]);
  });

  test(`says what didn't load and asks for it again`, async () => {
    broken = [`/details`, `/runs`, `/list`];
    await open();
    expect([...root.querySelectorAll(`[role=alert]`)].map(({ textContent }) => textContent)).to.deep.equal([`errorThe failing runs didn't loadTry again`, `The numbers didn't load. Try again`]);

    broken = [`/details`, `/list`];
    await click(`Try again`, `.flaky-state`);
    expect(commits().length).to.equal(2);

    broken = [`/details`];
    await click(`Ticket and Resolve didn't load`);
    expect(text(`h1`)).to.equal(`Test 1`);

    broken = [];
    await click(`Try again`, `aside`);
    expect(text(`h1`)).to.equal(`Applies a coupon`);
    expect(root.querySelector(`[role=alert]`)).to.equal(null);
  });

  test(`says so when the test never failed`, async () => {
    runs = [];
    await open();
    expect(text(`.flaky-state h3`)).to.equal(`No failing runs`);
    expect(asked.some((request) => request.startsWith(`/list`))).to.equal(false);
  });

  test(`leads back to the list with its filter`, async () => {
    location.search = `?query=%40git.branch%3Amain`;
    await open();
    expect(root.querySelector(`a`).getAttribute(`href`)).to.equal(`..?query=%40git.branch%3Amain`);
  });
});
