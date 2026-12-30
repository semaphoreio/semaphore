import { expect } from "chai";
import { afterEach, before, beforeEach, describe, test } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";

import { defineTimeAgoElement } from "../time_ago";
import { ApiPromotionEvent, Pipeline, Promotion } from "./model";
import { PromoteButton, PromoteDialog, Promotions, promoting } from "./promote";
import { popover } from "./store";

describe(`promote dialog`, () => {
  const realFetch = globalThis.fetch;
  let root: HTMLElement;
  let posted: unknown[];

  const param = (name: string, options: string[], default_value: string, required = false) => ({ name, options, default_value, required, description: `` });

  const open = (parameters: ReturnType<typeof param>[]) =>
    act(() => {
      promoting.value = {
        pipeline: { id: `ci`, name: `Build & test` } as Pipeline,
        promotion: { name: `Production`, trigger_url: `/promote`, parameters } as unknown as Promotion,
      };
      render(<PromoteDialog/>, root);
    });

  const submit = () =>
    act(async () => {
      root.querySelector(`form`).dispatchEvent(new Event(`submit`, { cancelable: true }));
      await new Promise((r) => setTimeout(r, 0));
    });

  beforeEach(() => {
    root = document.createElement(`div`);
    document.body.appendChild(root);
    posted = [];
    globalThis.fetch = ((_url: string, init: RequestInit) => {
      posted.push(JSON.parse(init.body as string));
      return Promise.resolve(new Response(`{}`, { status: 200 }));
    }) as typeof fetch;
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    promoting.value = null;
    globalThis.fetch = realFetch;
  });

  test(`leaves out an optional choice nobody picked and keeps defaults and text`, async () => {
    await open([param(`env`, [`staging`, `prod`], ``), param(`region`, [`eu`, `us`], `eu`), param(`note`, [], ``)]);

    const env = root.querySelector<HTMLSelectElement>(`#wf-map-param-env`);
    expect(env.value).to.eq(``);
    expect(env.options[0].textContent).to.eq(`Select an option`);
    expect(env.options[0].disabled).to.eq(true);
    expect([...env.options].map((o) => o.value)).to.deep.eq([``, `staging`, `prod`]);

    await submit();

    expect(posted).to.deep.eq([{ parameters: { region: `eu`, note: `` } }]);
  });

  test(`asks for a required choice before sending anything`, async () => {
    await open([param(`env`, [`staging`, `prod`], ``, true)]);

    await submit();

    expect(posted).to.deep.eq([]);
    expect(root.querySelector(`.wf-map-dialog-error`).textContent).to.eq(`Fill in env first.`);
  });

  test(`stays open when a press inside the dialog is released on the backdrop`, async () => {
    await open([param(`note`, [], ``)]);
    const backdrop = root.querySelector(`.wf-map-dialog-backdrop`);

    await act(() => {
      root.querySelector(`#wf-map-param-note`).dispatchEvent(new MouseEvent(`mousedown`, { bubbles: true }));
      backdrop.dispatchEvent(new MouseEvent(`click`, { bubbles: true }));
    });

    expect(promoting.value).to.not.eq(null);
    expect(root.querySelector(`.wf-map-dialog`)).to.not.eq(null);
  });

  test(`closes when the backdrop is pressed and released`, async () => {
    await open([param(`note`, [], ``)]);
    const backdrop = root.querySelector(`.wf-map-dialog-backdrop`);

    await act(() => {
      backdrop.dispatchEvent(new MouseEvent(`mousedown`, { bubbles: true }));
      backdrop.dispatchEvent(new MouseEvent(`click`, { bubbles: true }));
    });

    expect(promoting.value).to.eq(null);
  });
});

describe(`promote button`, () => {
  let root: HTMLElement;

  beforeEach(() => {
    root = document.createElement(`div`);
    document.body.appendChild(root);
  });

  afterEach(() => {
    render(null, root);
    root.remove();
  });

  const promotion = (name: string, runs: number) => ({ name, events: Array.from({ length: runs }, () => ({})) }) as unknown as Promotion;

  test(`is a primary button that says how many promotions the pipeline defines, whether they ran or not, in its tooltip`, async () => {
    for (const [promotions, tip] of [
      [[promotion(`Staging`, 2), promotion(`Production`, 0), promotion(`Canary`, 0)], `Promote: 3 promotions`],
      [[promotion(`Staging`, 1), promotion(`Production`, 1)], `Promote: 2 promotions`],
      [[promotion(`Production`, 0)], `Promote: 1 promotion`],
    ] as const) {
      await act(() => render(<PromoteButton p={{ id: `ci`, name: `Build`, promotions } as unknown as Pipeline}/>, root));
      const button = root.querySelector<HTMLElement>(`.wf-map-promote`);
      expect(button.classList.contains(`btn-primary`)).to.equal(true);
      expect(button.textContent).to.equal(`Promote ▾`);
      expect(button.dataset.tippyContent).to.equal(tip);
    }
  });

  test(`is not there without promotions`, async () => {
    await act(() => render(<PromoteButton p={{ id: `ci`, name: `Build`, promotions: [] } as unknown as Pipeline}/>, root));
    expect(root.querySelector(`.wf-map-promote`)).to.equal(null);
  });
});

describe(`promotions menu filter`, () => {
  let root: HTMLElement;
  let closeOnEscape: (e: KeyboardEvent) => void;
  const promotion = (name: string) => ({ name, events: [], can_promote: true, parameters: [], pipelines: [] }) as unknown as Promotion;
  const many = [`Staging`, `Production EU`, `Production US`, `Canary`, `Docs`, `Nightly image`, `Release notes`, `Mirror`, `Smoke tests`];
  const pipelineOf = (names: string[]) => ({ id: `ci`, name: `Build`, promotions: names.map(promotion) }) as unknown as Pipeline;
  const names = () => [...root.querySelectorAll(`.wf-map-promotion-name`)].map((n) => n.textContent);
  const filter = () => root.querySelector<HTMLInputElement>(`.wf-map-promotion-filter`);
  const show = (names: string[]) => act(() => render(<Promotions p={pipelineOf(names)}/>, root));
  const type = (text: string) =>
    act(() => {
      filter().value = text;
      filter().dispatchEvent(new Event(`input`, { bubbles: true }));
    });
  const press = (key: string) =>
    act(() => {
      filter().dispatchEvent(new KeyboardEvent(`keydown`, { key, bubbles: true, cancelable: true }));
    });

  beforeEach(() => {
    root = document.createElement(`div`);
    document.body.appendChild(root);
    popover.value = { kind: `promote`, id: `ci`, x: 0, y: 0 } as typeof popover.value;
    closeOnEscape = (e) => e.key === `Escape` && (popover.value = null);
    document.addEventListener(`keydown`, closeOnEscape);
  });

  afterEach(() => {
    document.removeEventListener(`keydown`, closeOnEscape);
    render(null, root);
    root.remove();
    popover.value = null;
    promoting.value = null;
  });

  test(`is left out for eight promotions or fewer, and the first one is focused instead`, async () => {
    await show(many.slice(0, 8));
    expect(filter()).to.equal(null);
    expect(root.querySelector(`.wf-map-menu-head`).textContent).to.equal(`Promote to`);
    expect(document.activeElement).to.equal(root.querySelector(`.wf-map-promotion`));
  });

  test(`is focused when the menu opens with more than eight promotions, under a heading that counts them`, async () => {
    await show(many);
    expect(document.activeElement).to.equal(filter());
    expect(root.querySelector(`.wf-map-menu-head`).textContent).to.equal(`Promote to9 promotions`);
    expect(names()).to.deep.equal(many);
  });

  test(`narrows the list by name, ignoring case`, async () => {
    await show(many);
    await type(`  prod `);
    expect(names()).to.deep.equal([`Production EU`, `Production US`]);
    await type(`US`);
    expect(names()).to.deep.equal([`Production US`]);
  });

  test(`says so when nothing matches`, async () => {
    await show(many);
    await type(`weekly`);
    expect(names()).to.deep.equal([]);
    expect(root.querySelector(`.wf-map-promotion-none`).textContent).to.equal(`No promotion matches “weekly”`);
  });

  test(`clears on the first Escape and closes the menu on the second`, async () => {
    await show(many);
    await type(`can`);
    await press(`Escape`);
    expect(filter().value).to.equal(``);
    expect(names()).to.have.length(9);
    expect(popover.value).to.not.equal(null);
    await press(`Escape`);
    expect(popover.value).to.equal(null);
  });

  test(`does not promote on Enter`, async () => {
    await show(many);
    await type(`Canary`);
    await press(`Enter`);
    expect(promoting.value).to.equal(null);
    expect(popover.value).to.not.equal(null);
  });
});

describe(`promotions menu rows`, () => {
  let root: HTMLElement;
  const promotion = (name: string, can_promote: boolean, deployment: Promotion[`deployment`] = null) => ({ name, events: [], can_promote, deployment, parameters: [], pipelines: [] }) as unknown as Promotion;
  const row = (name: string) => [...root.querySelectorAll<HTMLButtonElement>(`.wf-map-promotion`)].find((r) => r.querySelector(`.wf-map-promotion-name`).textContent === name);
  const show = (...promotions: Promotion[]) => act(() => render(<Promotions p={{ id: `ci`, name: `Build`, promotions } as unknown as Pipeline}/>, root));

  beforeEach(() => {
    root = document.createElement(`div`);
    document.body.appendChild(root);
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    popover.value = null;
    promoting.value = null;
  });

  test(`opens the promotion's confirmation and closes the menu when a row is clicked`, async () => {
    const production = promotion(`Production`, true);
    popover.value = { kind: `promote`, id: `ci`, x: 0, y: 0 } as typeof popover.value;
    await show(promotion(`Staging`, true), production);
    expect(row(`Production`).getAttribute(`role`)).to.equal(`menuitem`);
    expect(row(`Production`).title).to.equal(`Promote Build to Production`);
    await act(() => row(`Production`).click());
    expect(promoting.value.promotion).to.equal(production);
    expect(popover.value).to.equal(null);
  });

  test(`shows the deployment target's message when it blocks the promotion, with a closed lock`, async () => {
    await show(promotion(`Production`, false, { name: `prod`, allowed: false, message: `Deployments from branch "dev" to prod Deployment Target are forbidden` }));
    const note = row(`Production`).querySelector(`.wf-map-promotion-note`);
    expect(note.textContent).to.equal(`Deployments from branch "dev" to prod Deployment Target are forbidden`);
    expect(note.classList.contains(`blocked`)).to.equal(true);
    expect(row(`Production`).disabled).to.equal(true);
    const icon = row(`Production`).querySelector(`.wf-map-promotion-icon`);
    expect([icon.textContent, icon.classList.contains(`blocked`)]).to.deep.equal([`lock`, true]);
  });

  test(`marks a deployment target the user may deploy to with an open lock`, async () => {
    await show(promotion(`Production`, true, { name: `prod`, allowed: true, message: `You can deploy to prod Deployment Target` }), promotion(`Staging`, true));
    const icon = (name: string) => row(name).querySelector(`.wf-map-promotion-icon`);
    expect([icon(`Production`).textContent, icon(`Production`).classList.contains(`allowed`)]).to.deep.equal([`lock_open`, true]);
    expect([icon(`Staging`).textContent, icon(`Staging`).matches(`.allowed, .blocked`)]).to.deep.equal([`rocket_launch`, false]);
  });

  test(`names the deployment target when it sends no message`, async () => {
    await show(promotion(`Production`, false, { name: `prod`, allowed: false, message: null }));
    expect(row(`Production`).querySelector(`.wf-map-promotion-note`).textContent).to.equal(`Blocked by the prod deployment target`);
  });

  test(`says when the user may not promote at all`, async () => {
    await show(promotion(`Staging`, false), promotion(`Production`, false, { name: `prod`, allowed: true, message: `You can deploy to prod Deployment Target` }));
    for (const name of [`Staging`, `Production`]) {
      expect(row(name).querySelector(`.wf-map-promotion-note`).textContent).to.equal(`You don't have permission to promote`);
      expect(row(name).disabled).to.equal(true);
    }
  });

  test(`shows no note for a promotion that can run and never ran`, async () => {
    await show(promotion(`Staging`, true), promotion(`Production`, true, { name: `prod`, allowed: true, message: `You can deploy to prod Deployment Target` }));
    for (const name of [`Staging`, `Production`]) {
      expect(row(name).querySelector(`.wf-map-promotion-note`)).to.equal(null);
      expect(row(name).disabled).to.equal(false);
    }
  });
});

describe(`promotions menu notes`, () => {
  let root: HTMLElement;
  const event = (triggered_at: number, over: Partial<ApiPromotionEvent> = {}): ApiPromotionEvent => ({ pipeline_id: `p${triggered_at}`, processed: true, result: `PASSED`, auto: false, triggered_at, author: `Ana Kowalska`, ...over });
  const run = (id: string) => ({ id, name: `Production`, parameters: [{ name: `ENV`, value: `eu` }] }) as unknown as Pipeline;
  const promotion = (events: ApiPromotionEvent[], over: Partial<Promotion> = {}) => ({ name: `Production`, events, can_promote: true, deployment: null, parameters: [], pipelines: [], starting: false, ...over }) as unknown as Promotion;
  const show = (...promotions: Promotion[]) => act(() => render(<Promotions p={{ id: `ci`, name: `Build`, promotions } as unknown as Pipeline}/>, root));
  const notes = () => [...root.querySelectorAll(`.wf-map-promotion-note`)].map((n) => n.textContent);
  const time = () => root.querySelector<HTMLElement & { datetime: string, }>(`.wf-map-promotion-note time-ago`);

  before(() => {
    globalThis.customElements = document.defaultView.customElements;
    defineTimeAgoElement();
  });

  beforeEach(() => {
    root = document.createElement(`div`);
    document.body.appendChild(root);
  });

  afterEach(() => {
    render(null, root);
    root.remove();
  });

  test(`keep no history: no runs, no parameters, no one who promoted`, async () => {
    await show(
      promotion([event(1700000000), event(1700003600, { author: `Bo Svensson` })], { pipelines: [run(`p1700000000`), run(`p1700003600`)] }),
      promotion([event(1700000000, { auto: true, author: null })], { name: `Staging` })
    );
    expect(notes()).to.deep.equal([]);
    expect(root.querySelector(`a`)).to.equal(null);
    expect(root.textContent).to.not.match(/ENV|Bo S|Auto-promoted/);
  });

  test(`show the time of a failed promotion, which made no pipeline to show on the map`, async () => {
    await show(promotion([event(1700000000, { result: `FAILED`, pipeline_id: null })]));
    expect(notes()).to.deep.equal([`Failed to promote · ${time().textContent}`]);
    expect(time().datetime).to.equal(`2023-11-14T22:13:20.000Z`);
  });

  test(`show no time while a promotion is starting`, async () => {
    await show(promotion([event(1700000000), event(1700003600, { processed: false, result: `` })], { starting: true }));
    expect(notes()).to.deep.equal([`Starting promotion…`]);
    expect(time()).to.equal(null);
  });

  test(`move to the new time when another promotion fails`, async () => {
    await show(promotion([event(1700000000, { result: `FAILED`, pipeline_id: null })]));
    const first = time();
    await show(promotion([event(1700000000, { result: `FAILED`, pipeline_id: null }), event(1700007200, { result: `FAILED`, pipeline_id: null })]));
    expect(time()).to.not.equal(first);
    expect(time().datetime).to.equal(`2023-11-15T00:13:20.000Z`);
  });
});
