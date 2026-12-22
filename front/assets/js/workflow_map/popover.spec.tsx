import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";

import { GroupList, openPipelines } from "./map";
import { ApiPipelineDetail } from "./model";
import { Popover } from "./popover";
import { groupOf } from "./layout";
import { details, focus, popover, resetState, tree, workflow } from "./store";

const promotion = (name: string) => ({ name, trigger_url: `#`, can_promote: true, deployment: null, parameters: [], events: [] });

const detail = (id: string, promotions: string[]): ApiPipelineDetail => ({
  id,
  state: `DONE`,
  result: `PASSED`,
  error_html: null,
  init_job: null,
  done: true,
  promotions: promotions.map(promotion),
  blocks: [{ name: `Unit`, dependencies: [], jobs: [{ id: `${id}-job`, name: `jest`, status: `passed`, started_at: 1, finished_at: 2, reused: false }] }],
  after_jobs: [],
});

const pipeline = (id: string, name: string, parent_id: string | null) => ({
  id,
  name,
  yaml_file: `.semaphore/${id}.yml`,
  state: `DONE`,
  result: `PASSED`,
  result_reason: null,
  parent_id,
  trigger: `AUTO_PROMOTION`,
  triggerer: { text: `Auto promoted`, link: null, owner: null, stopped: false, stopped_by: null },
  switch_id: null,
  created_at: 1,
  running_at: 1,
  done_at: 2,
  stop_url: null,
  rebuild_url: null,
});

describe(`promotions popover`, () => {
  let root: HTMLElement;
  const more = (id: string) => Array.from({ length: 7 }, (_, i) => `${id} target ${i + 1}`);
  const filter = () => root.querySelector<HTMLInputElement>(`.wf-map-promotion-filter`);
  const names = () => [...root.querySelectorAll(`.wf-map-promotion-name`)].map((n) => n.textContent);
  const openFor = (id: string) =>
    act(() => {
      popover.value = { kind: `promote`, id, x: 0, y: 0 };
    });

  beforeEach(async () => {
    resetState(`ci`);
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), pipeline(`deploy`, `Deploy`, `ci`)] };
    details.value = {
      ci: detail(`ci`, [`Deploy`, `Docs`, ...more(`ci`)]),
      deploy: detail(`deploy`, [`Production`, `Canary`, ...more(`deploy`)]),
    };
    root = document.createElement(`div`);
    document.body.appendChild(root);
    await openFor(`ci`);
    await act(() => render(<Popover/>, root));
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    popover.value = null;
    tree.value = null;
    details.value = {};
  });

  test(`gives the keyboard focus back to the button that opened it when Escape closes it`, async () => {
    const trigger = document.createElement(`button`);
    trigger.setAttribute(`data-popover-trigger`, ``);
    trigger.setAttribute(`aria-expanded`, `true`);
    root.before(trigger);
    expect(document.activeElement).to.not.equal(trigger);
    await act(() => {
      document.dispatchEvent(new KeyboardEvent(`keydown`, { key: `Escape` }));
    });
    expect(popover.value).to.equal(null);
    expect(document.activeElement).to.equal(trigger);
    trigger.remove();
  });

  test(`opens another pipeline's menu with an empty filter, its full list and the input focused`, async () => {
    await act(() => {
      filter().value = `docs`;
      filter().dispatchEvent(new Event(`input`, { bubbles: true }));
    });
    expect(names()).to.deep.equal([`Docs`]);

    await openFor(`deploy`);

    expect(filter().value).to.equal(``);
    expect(names()).to.deep.equal([`Production`, `Canary`, ...more(`deploy`)]);
    expect(document.activeElement).to.equal(filter());
  });
});

describe(`runs pop-up of a promotion group`, () => {
  let root: HTMLElement;
  const run = (n: number, result: string, author: string | null, params: Record<string, string>) => ({
    ...pipeline(`run${n}`, `Deploy`, `ci`),
    trigger: `PROMOTION`,
    result,
    created_at: n,
    parameters: Object.entries(params).map(([name, value]) => ({ name, value })),
    author,
  });
  const show = async (runs: ReturnType<typeof run>[]) => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), ...runs] };
    details.value = {
      ci: {
        ...detail(`ci`, []),
        promotions: [{ ...promotion(`Deploy`), events: runs.map((r) => ({ pipeline_id: r.id, processed: true, result: r.result, auto: r.author === null, triggered_at: r.created_at, author: r.author })) }],
      },
    };
    await act(() => {
      popover.value = { kind: `runs`, id: `group:ci:Deploy`, x: 500, y: 300 };
    });
  };
  const lines = (e: Element) => [...e.querySelectorAll(`.wf-map-param-line`)].map((l) => [...l.children].map((c) => c.textContent).join(` `));
  const rows = () => [...root.querySelectorAll(`.wf-map-run-rows > li`)].map((r) => [r.querySelector(`.wf-map-run-number`).textContent, lines(r).join(`, `) || null, r.querySelector(`.wf-map-run-who`).textContent]);
  const filter = () => root.querySelector<HTMLInputElement>(`.wf-map-promotion-filter`);
  const type = (text: string) =>
    act(() => {
      filter().value = text;
      filter().dispatchEvent(new Event(`input`, { bubbles: true }));
    });
  const place = () => {
    const style = root.querySelector<HTMLElement>(`.wf-map-menu`).style;
    return [parseFloat(style.left), parseFloat(style.top)];
  };
  const six = () => [
    run(1, `PASSED`, `Ana Novak`, { CHANNEL: `stable`, IMAGE: `base-1` }),
    run(2, `PASSED`, `Ana Novak`, { CHANNEL: `beta`, IMAGE: `base-2` }),
    run(3, `FAILED`, `Luka Horvat`, { CHANNEL: `beta`, IMAGE: `base-3` }),
    run(4, `PASSED`, null, { CHANNEL: `stable`, IMAGE: `base-4` }),
    run(5, `PASSED`, `Ana Novak`, { CHANNEL: `beta`, IMAGE: `base-5` }),
    run(6, `PASSED`, `Ana Novak`, { CHANNEL: `beta`, IMAGE: `` }),
  ];

  beforeEach(async () => {
    resetState(`ci`);
    root = document.createElement(`div`);
    document.body.appendChild(root);
    await act(() => render(<Popover/>, root));
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    popover.value = null;
    tree.value = null;
    details.value = {};
  });

  test(`clears the filter on the first Escape and closes on the second`, async () => {
    const escape = () =>
      act(() => {
        filter().dispatchEvent(new KeyboardEvent(`keydown`, { key: `Escape`, bubbles: true, cancelable: true }));
      });
    await show(six());
    await type(`luka`);
    expect(rows()).to.have.length(1);
    await escape();
    expect(filter().value).to.equal(``);
    expect(rows()).to.have.length(6);
    await escape();
    expect(popover.value).to.equal(null);
  });

  test(`lists the runs newest first by number, parameters and who started them, under the promotion's name and counts, with a filter however few they are`, async () => {
    await show(six().slice(0, 3));
    expect(root.querySelector(`.wf-map-runs-title`).textContent).to.equal(`Deploy`);
    expect(root.querySelector(`.wf-map-runs-total`).textContent).to.equal(`3 runs`);
    expect([...root.querySelectorAll(`.wf-map-runs-head .wf-map-count`)].map((c) => c.getAttribute(`title`))).to.deep.equal([`2 passed`, `1 failed`]);
    expect(rows()).to.deep.equal([
      [`#3`, `IMAGE base-3, CHANNEL beta`, `by Luka Horvat`],
      [`#2`, `IMAGE base-2, CHANNEL beta`, `by Ana Novak`],
      [`#1`, `IMAGE base-1, CHANNEL stable`, `by Ana Novak`],
    ]);
    expect(filter()).to.not.equal(null);
  });

  test(`numbers the runs by their place in the promotion, oldest first, whatever their pipelines are named`, async () => {
    const named = [`PHP 8.3.0`, `PHP 8.4.2`, `PHP 8.5.11`];
    await show(six().slice(0, 3).map((r, i) => ({ ...r, name: named[i] })));
    expect(rows().map((r) => r[0])).to.deep.equal([`#3`, `#2`, `#1`]);
    expect(workflow.value.pipelines.filter((p) => p.parent).map((p) => [p.name, groupOf(p).number])).to.deep.equal([[`PHP 8.3.0`, 1], [`PHP 8.4.2`, 2], [`PHP 8.5.11`, 3]]);
  });

  test(`numbers each promotion's runs on their own when the runs of two promotions share a name`, async () => {
    const runs = [1, 2, 3, 4].map((n) => run(n, `PASSED`, `Ana Novak`, {}));
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), ...runs] };
    const events = (ids: string[]) => ids.map((id, i) => ({ pipeline_id: id, processed: true, result: `PASSED`, auto: false, triggered_at: i, author: `Ana Novak` }));
    details.value = { ci: { ...detail(`ci`, []), promotions: [{ ...promotion(`Deploy EU`), events: events([`run1`, `run3`]) }, { ...promotion(`Deploy US`), events: events([`run2`, `run4`]) }] } };
    expect(workflow.value.pipelines.filter((p) => p.parent).map((p) => [p.id, groupOf(p).promotion.name, groupOf(p).number])).to.deep.equal([
      [`run1`, `Deploy EU`, 1],
      [`run2`, `Deploy US`, 1],
      [`run3`, `Deploy EU`, 2],
      [`run4`, `Deploy US`, 2],
    ]);
    await act(() => {
      popover.value = { kind: `runs`, id: `group:ci:Deploy EU`, x: 500, y: 300 };
    });
    expect(rows().map((r) => r[0])).to.deep.equal([`#2`, `#1`]);
  });

  test(`starts afresh when it switches straight to another frame's list: empty filter, focus in it`, async () => {
    const runs = [...six(), ...six().map((r, i) => run(7 + i, r.result, r.author, {}))];
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), ...runs] };
    const events = (ids: string[]) => ids.map((id, i) => ({ pipeline_id: id, processed: true, result: `PASSED`, auto: false, triggered_at: i, author: `Ana Novak` }));
    const ids = runs.map((r) => r.id);
    details.value = { ci: { ...detail(`ci`, []), promotions: [{ ...promotion(`Deploy EU`), events: events(ids.slice(0, 6)) }, { ...promotion(`Deploy US`), events: events(ids.slice(6)) }] } };
    await act(() => {
      popover.value = { kind: `runs`, id: `group:ci:Deploy EU`, x: 500, y: 300 };
    });
    await type(`beta`);
    expect(rows().length).to.equal(4);
    await act(() => {
      popover.value = { kind: `runs`, id: `group:ci:Deploy US`, x: 500, y: 300 };
    });
    expect(root.querySelector(`.wf-map-runs-title`).textContent).to.equal(`Deploy US`);
    expect(filter().value).to.equal(``);
    expect(rows().length).to.equal(6);
    expect(document.activeElement).to.equal(filter());
  });

  test(`counts only the runs that passed as passed`, async () => {
    await show([run(1, `PASSED`, `Ana Novak`, {}), { ...run(2, ``, `Ana Novak`, {}), state: `RUNNING` }, run(3, `STOPPED`, `Ana Novak`, {}), run(4, `FAILED`, `Ana Novak`, {})]);
    expect([...root.querySelectorAll(`.wf-map-runs-head .wf-map-count`)].map((c) => c.getAttribute(`title`))).to.deep.equal([`1 passed`, `1 failed`]);
  });

  test(`moves the focus to the filter when it opens`, async () => {
    await show(six().slice(0, 2));
    expect(document.activeElement).to.equal(filter());
  });

  test(`filters the runs by a parameter, by who started them or by the run's name, and leaves out empty values`, async () => {
    await show(six());
    expect(filter().placeholder).to.equal(`Filter by name, parameter or person`);
    expect(rows()[0]).to.deep.equal([`#6`, `CHANNEL beta`, `by Ana Novak`]);
    await type(`stable`);
    expect(rows().map((r) => r[0])).to.deep.equal([`#4`, `#1`]);
    expect(rows()[0][2]).to.equal(`auto-promoted`);
    await type(`LUKA`);
    expect(rows().map((r) => r[0])).to.deep.equal([`#3`]);
    await type(`DEPLOY`);
    expect(rows()).to.have.length(6);
    await type(`nightly`);
    expect(root.querySelector(`.wf-map-promotion-none`).textContent).to.equal(`No run matches “nightly”`);
  });

  test(`marks a run whose failed jobs were rerun, with how the latest rerun went`, async () => {
    await show(six().slice(0, 3));
    tree.value = { ...tree.value, pipelines: [...tree.value.pipelines, { ...pipeline(`rr1`, `Deploy`, `run3`), trigger: `PIPELINE_PARTIAL_RERUN`, result: `PASSED`, created_at: 9 }] };
    await act(() => {
      popover.value = { kind: `runs`, id: `group:ci:Deploy`, x: 500, y: 300 };
    });
    expect([...root.querySelectorAll(`.wf-map-run-row`)].map((r) => r.querySelector(`.wf-map-rerun-mark`)?.getAttribute(`aria-label`) ?? null)).to.deep.equal([`Failed jobs rerun: passed`, null, null]);
    expect(root.querySelector<HTMLElement>(`.wf-map-rerun-mark`).dataset.tippyContent).to.equal(`Failed jobs rerun: passed`);
    expect(rows().map((r) => r[0])).to.deep.equal([`#3`, `#2`, `#1`]);
  });

  test(`shows a run's parameters as the group's rows do, one per line and at most three, the ones the filter matches first, and counts the rest on a button beside the row`, async () => {
    const params = { A_FLAG: `on`, B_MODE: `fast`, REGION: `eu`, URL: `https://registry.example.com/images/api` };
    await show([run(1, `PASSED`, `Ana Novak`, params), run(2, `PASSED`, `Ana Novak`, {})]);
    const last = () => root.querySelector(`.wf-map-run-rows > li:last-child`);
    expect(lines(last())).to.deep.equal([`A_FLAG on`, `REGION eu`, `B_MODE fast`]);
    expect(last().querySelector(`a + .wf-map-params-more`).textContent).to.equal(`+1 more`);
    expect(last().querySelector(`.wf-map-param-lines`).hasAttribute(`title`)).to.equal(false);
    await type(`Registry`);
    expect(lines(last())).to.deep.equal([`URL https://registry.example.com/images/api`, `A_FLAG on`, `REGION eu`]);
  });

  test(`widens the names' column for a parameter that only the filter brings up`, async () => {
    await show([run(1, `PASSED`, `Ana Novak`, { A: `1`, B: `1`, C: `1`, LONG_NAME: `x` }), run(2, `PASSED`, `Ana Novak`, { A: `2`, B: `2`, C: `2` })]);
    const width = () => root.querySelector<HTMLElement>(`.wf-map-run-rows .wf-map-param-name`).style.width;
    expect(width()).to.equal(`calc(1ch + .5px)`);
    await type(`long`);
    expect(width()).to.equal(`calc(9ch + .5px)`);
  });

  test(`puts first the parameters whose value differs between the runs, after the ones the filter matches`, async () => {
    const same = { A_FLAG: `on`, B_MODE: `fast`, NOTE: `x` };
    await show([run(1, `PASSED`, `Ana Novak`, { ...same, REGION: `eu` }), run(2, `PASSED`, `Ana Novak`, { ...same, REGION: `us` }), run(3, `PASSED`, `Ana Novak`, same)]);
    const first = () => [...root.querySelectorAll(`.wf-map-run-rows > li`)].map((li) => lines(li).slice(0, 2));
    expect(first()).to.deep.equal([[`A_FLAG on`, `B_MODE fast`], [`REGION us`, `A_FLAG on`], [`REGION eu`, `A_FLAG on`]]);
    await type(`note`);
    expect(first()).to.deep.equal([[`NOTE x`, `A_FLAG on`], [`NOTE x`, `REGION us`], [`NOTE x`, `REGION eu`]]);
    await type(`region`);
    expect(first()).to.deep.equal([[`REGION us`, `A_FLAG on`], [`REGION eu`, `A_FLAG on`]]);

    await type(``);
    await show([run(1, `PASSED`, `Ana Novak`, { ...same, Z_HOTFIX: `yes` }), run(2, `PASSED`, `Ana Novak`, same)]);
    expect(first()).to.deep.equal([[`A_FLAG on`, `B_MODE fast`], [`Z_HOTFIX yes`, `A_FLAG on`]]);
  });

  test(`shows a run's own name next to who started it when it differs from the promotion's`, async () => {
    await show([{ ...run(1, `PASSED`, `Ana Novak`, {}), name: `Deploy api to eu-west` }, { ...run(2, `PASSED`, null, {}), name: `deploy` }]);
    expect(rows().map((r) => r[2])).to.deep.equal([`auto-promoted`, `Deploy api to eu-west · by Ana Novak`]);
    await type(`api`);
    expect(rows().map((r) => r[2])).to.deep.equal([`Deploy api to eu-west · by Ana Novak`]);
  });

  test(`shows a run on the map and closes when a row is clicked, and links each row to its run`, async () => {
    await show(six().slice(0, 2));
    const row = root.querySelector<HTMLAnchorElement>(`.wf-map-run-row`);
    expect(row.getAttribute(`href`)).to.equal(`?pipeline_id=run2`);
    await act(() => {
      row.dispatchEvent(new MouseEvent(`click`, { bubbles: true, cancelable: true }));
    });
    expect(popover.value).to.equal(null);
    expect(focus.value).to.deep.include({ kind: `pipeline`, id: `run2` });
  });

  test(`shows a run on the map when its parameters line is clicked, as a click on the rest of the row does`, async () => {
    await show([run(1, `PASSED`, `Ana Novak`, { IMAGE_TAG: `v1` }), run(2, `PASSED`, `Ana Novak`, { IMAGE_TAG: `v2` })]);
    const value = root.querySelector<HTMLElement>(`.wf-map-run-rows > li:last-child .wf-map-param-value`);
    expect(value.textContent).to.equal(`v1`);
    await act(() => {
      value.dispatchEvent(new MouseEvent(`click`, { bubbles: true, cancelable: true }));
    });
    expect(popover.value).to.equal(null);
    expect(focus.value).to.deep.include({ kind: `pipeline`, id: `run1` });
  });

  for (const key of [`metaKey`, `ctrlKey`, `shiftKey`, `altKey`]) {
    test(`leaves a ${key} click on a run to the browser and keeps the list open`, async () => {
      await show(six().slice(0, 2));
      focus.value = null;
      const click = new MouseEvent(`click`, { bubbles: true, cancelable: true, [key]: true });
      await act(() => {
        root.querySelector(`.wf-map-run-row`).dispatchEvent(click);
      });
      expect(click.defaultPrevented).to.equal(false);
      expect(popover.value).to.not.equal(null);
      expect(focus.value).to.equal(null);
    });
  }

  test(`opens beside the frame, right of it when there is room, else left of it, else under its button`, async () => {
    const real = { innerWidth: window.innerWidth, innerHeight: window.innerHeight };
    Object.assign(window, { innerWidth: 1440, innerHeight: 900 });
    try {
      const W = 1440;
      await show(six().slice(0, 2));
      await act(() => {
        popover.value = { ...popover.value, beside: { left: 40, right: 240, top: 120 } };
      });
      expect(place()).to.deep.equal([248, 120]);
      await act(() => {
        popover.value = { ...popover.value, beside: { left: W - 200, right: W - 20, top: 120 } };
      });
      expect(place()).to.deep.equal([W - 200 - 8 - 456, 120]);
      await act(() => {
        popover.value = { ...popover.value, beside: { left: 100, right: W - 100, top: -400 } };
      });
      expect(place()).to.deep.equal([500, 300]);
      await act(() => {
        popover.value = { ...popover.value, beside: { left: 40, right: 240, top: -400 } };
      });
      expect(place()).to.deep.equal([248, 16]);
    } finally {
      Object.assign(window, real);
    }
  });
});

describe(`all parameters of a run, from the rows of a group and of the runs list`, () => {
  let root: HTMLElement;
  const params = { A: `1`, B: `2`, C: `3`, D: `4` };
  const run = (id: string) => ({ ...pipeline(id, `Deploy`, `ci`), trigger: `PROMOTION`, parameters: Object.entries(params).map(([name, value]) => ({ name, value })) });
  const wait = (ms: number) => act(() => new Promise<void>((done) => void setTimeout(done, ms)));
  const point = (el: Element, type: string) =>
    act(() => {
      el.dispatchEvent(new MouseEvent(type, { bubbles: type.startsWith(`pointer`) }));
    });
  const key = (k: string) =>
    act(() => {
      (document.activeElement ?? document.body).dispatchEvent(new KeyboardEvent(`keydown`, { key: k, bubbles: true }));
    });
  const more = (at: `group` | `run`, i = 0) => root.querySelectorAll<HTMLButtonElement>(`.wf-map-${at}-rows .wf-map-params-more`)[i];
  const panel = () => root.querySelector<HTMLElement>(`.wf-map-params-dialog`);
  const list = () => root.querySelector<HTMLInputElement>(`.wf-map-promotion-filter`);
  const openList = () => act(() => root.querySelector<HTMLButtonElement>(`.wf-map-group-filter`).click());

  beforeEach(async () => {
    resetState(`ci`);
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), run(`run1`), run(`run2`)] };
    details.value = { ci: { ...detail(`ci`, []), promotions: [{ ...promotion(`Deploy`), events: [`run1`, `run2`].map((id, i) => ({ pipeline_id: id, processed: true, result: `PASSED`, auto: false, triggered_at: i, author: `Ana Novak` })) }] } };
    openPipelines.value = new Set();
    root = document.createElement(`div`);
    document.body.appendChild(root);
    const g = groupOf(workflow.value.pipelineById.get(`run1`));
    await act(() => render(<><GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/><Popover/></>, root));
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    popover.value = null;
    tree.value = null;
    details.value = {};
  });

  test(`a click opens them with the focus, without opening the run, and a second click or Escape closes them`, async () => {
    expect(more(`group`).closest(`[role="button"], a`)).to.equal(null);
    expect(more(`group`).classList.contains(`nopan`)).to.equal(true);
    more(`group`).focus();
    await act(() => more(`group`).click());
    expect(panel().querySelectorAll(`dt`).length).to.equal(4);
    expect([document.activeElement, more(`group`).getAttribute(`aria-expanded`), more(`group`, 1).getAttribute(`aria-expanded`)]).to.deep.equal([panel(), `true`, `false`]);
    expect(openPipelines.value.size).to.equal(0);
    await key(`Escape`);
    expect([panel(), document.activeElement]).to.deep.equal([null, more(`group`)]);
    await act(() => more(`group`).click());
    await act(() => more(`group`).click());
    expect(panel()).to.equal(null);
  });

  test(`the mouse resting on the button opens them without taking the focus, passing over it does not, and a click before that opens them at once`, async () => {
    await point(more(`group`), `mousemove`);
    await wait(100);
    await point(more(`group`), `mouseleave`);
    await wait(300);
    expect(panel()).to.equal(null);
    await point(more(`group`), `mouseleave`);
    await point(more(`group`), `mousemove`);
    await act(() => more(`group`).click());
    await wait(300);
    expect(document.activeElement).to.equal(panel());
    await act(() => more(`group`).click());
    expect(panel()).to.equal(null);
    await point(more(`group`), `mouseleave`);
    await point(more(`group`), `mousemove`);
    await act(() => more(`group`).click());
    await act(() => more(`group`).click());
    await wait(300);
    expect(panel()).to.equal(null);
    await point(more(`group`), `mouseleave`);
    await point(more(`group`), `mousemove`);
    await wait(300);
    expect(panel()).to.not.equal(null);
    expect(document.activeElement).to.equal(document.body);
    await act(() => more(`group`).click());
    expect(document.activeElement).to.equal(panel());
    await point(root, `pointerover`);
    await wait(300);
    expect(panel()).to.not.equal(null);
  });

  test(`the button appearing under a mouse that rests does not open them, and after a click or Escape they stay closed until the mouse leaves the button`, async () => {
    const button = more(`group`);
    await point(button, `mouseenter`);
    await wait(300);
    expect(panel()).to.equal(null);
    await point(button, `mousemove`);
    await wait(150);
    await point(button, `mousemove`);
    await wait(150);
    expect(panel()).to.not.equal(null);
    await key(`Escape`);
    await point(button, `mousemove`);
    await wait(300);
    expect(panel()).to.equal(null);
    await act(() => button.click());
    await act(() => button.click());
    await point(button, `mousemove`);
    await wait(300);
    expect(panel()).to.equal(null);
    await point(button, `mouseleave`);
    await point(button, `mousemove`);
    await wait(300);
    expect(panel()).to.not.equal(null);
  });

  test(`opened by the mouse they stay while it is on them, also after a short way across the map, and close when it leaves or on Escape`, async () => {
    const rest = async () => {
      await point(more(`group`), `mousemove`);
      await wait(300);
    };
    await rest();
    await point(root, `pointerover`);
    await wait(40);
    await point(root.querySelector(`.wf-map-group`), `pointerover`);
    await wait(40);
    await point(panel().querySelector(`dd`), `pointerover`);
    await wait(300);
    expect(panel()).to.not.equal(null);
    await point(root, `pointerover`);
    await wait(120);
    await point(root.querySelector(`.wf-map-group`), `pointerover`);
    await wait(120);
    expect(panel()).to.equal(null);
    await rest();
    await key(`Escape`);
    expect(panel()).to.equal(null);
  });

  test(`in the runs list they open over the list, which stays with its filter until it is closed itself`, async () => {
    await openList();
    await act(() => {
      list().value = `ana`;
      list().dispatchEvent(new Event(`input`, { bubbles: true }));
    });
    await point(more(`run`), `mousemove`);
    await wait(300);
    expect([panel() !== null, document.activeElement, list().value]).to.deep.equal([true, list(), `ana`]);
    expect(root.querySelector(`.wf-map-group-filter`).getAttribute(`aria-expanded`)).to.equal(`true`);
    await key(`Escape`);
    expect([panel(), list().value]).to.deep.equal([null, `ana`]);

    more(`run`, 1).focus();
    await act(() => more(`run`, 1).click());
    expect(document.activeElement).to.equal(panel());
    await key(`Escape`);
    expect([panel(), document.activeElement, list().value]).to.deep.equal([null, more(`run`, 1), `ana`]);

    await act(() => more(`run`).click());
    await point(list(), `pointerdown`);
    expect([panel(), list().value]).to.deep.equal([null, `ana`]);
    await act(() => more(`run`).click());
    await point(document.body, `pointerdown`);
    expect([panel(), list()]).to.deep.equal([null, null]);
  });

  test(`they open under their button, and right above it when the window has too little room below and more above`, async () => {
    const real = { innerWidth: window.innerWidth, innerHeight: window.innerHeight };
    Object.assign(window, { innerWidth: 1440, innerHeight: 900 });
    try {
      const opened = async (at: `group` | `run`, top: number) => {
        more(at).getBoundingClientRect = () => ({ left: 600, right: 640, top, bottom: top + 16 }) as DOMRect;
        await act(() => more(at).click());
        const { left, top: from, bottom, maxHeight } = panel().closest<HTMLElement>(`.wf-map-menu`).style;
        await key(`Escape`);
        return [left, from, bottom, maxHeight];
      };
      expect(await opened(`group`, 544)).to.deep.equal([`600px`, `564px`, ``, `320px`]);
      expect(await opened(`group`, 545)).to.deep.equal([`600px`, ``, `359px`, `525px`]);
      expect(await opened(`group`, 860)).to.deep.equal([`600px`, ``, `44px`, `840px`]);
      await openList();
      expect(await opened(`run`, 860)).to.deep.equal([`600px`, ``, `44px`, `840px`]);
      window.innerHeight = 400;
      expect(await opened(`run`, 100)).to.deep.equal([`600px`, `64px`, ``, `320px`]);
    } finally {
      Object.assign(window, real);
    }
  });

  test(`the mouse resting on a button does not replace a pop-up that was opened by a click`, async () => {
    await openList();
    await point(more(`group`), `mousemove`);
    await wait(300);
    expect([panel(), popover.value.kind]).to.deep.equal([null, `runs`]);
    await act(() => more(`run`).click());
    const first = panel();
    await point(more(`run`, 1), `mousemove`);
    await wait(300);
    expect(panel()).to.equal(first);
    expect(more(`run`).getAttribute(`aria-expanded`)).to.equal(`true`);
  });
});

describe(`parameters pop-up of a pipeline`, () => {
  let root: HTMLElement;
  const url = `https://registry.example.com/platform/backend/images/api-server-with-a-long-name`;

  beforeEach(async () => {
    resetState(`ci`);
    const params = { REPLICAS: `3`, URL: url, DRY_RUN: `false`, EMPTY: `` };
    tree.value = {
      root_pipeline_id: `ci`,
      pipelines: [pipeline(`ci`, `Build & test`, null), { ...pipeline(`deploy`, `Deploy`, `ci`), parameters: Object.entries(params).map(([name, value]) => ({ name, value })) }],
    };
    details.value = { ci: detail(`ci`, [`Deploy`]), deploy: detail(`deploy`, []) };
    root = document.createElement(`div`);
    document.body.appendChild(root);
    await act(() => render(<Popover/>, root));
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    popover.value = null;
    tree.value = null;
    details.value = {};
  });

  test(`lists every set parameter in full, name beside value, under their count, and takes the focus`, async () => {
    await act(() => {
      popover.value = { kind: `params`, id: `deploy`, x: 0, y: 0 };
    });
    const dialog = root.querySelector(`.wf-map-params-dialog`);
    expect([dialog.getAttribute(`role`), dialog.getAttribute(`aria-label`)]).to.deep.equal([`dialog`, `Parameters of Deploy`]);
    expect(dialog.querySelector(`.wf-map-menu-head`).textContent).to.equal(`3 parameters`);
    expect([...dialog.querySelectorAll(`.wf-map-params-table > *`)].map((e) => [e.tagName, e.textContent])).to.deep.equal([
      [`DT`, `DRY_RUN`], [`DD`, `false`],
      [`DT`, `REPLICAS`], [`DD`, `3`],
      [`DT`, `URL`], [`DD`, url],
    ]);
    expect(document.activeElement).to.equal(dialog);
  });

  test(`opens high enough to show at least 320 px of the list, as the pop-up of why a pipeline failed to start does, when its button is near the bottom of the window`, async () => {
    const real = window.innerHeight;
    Object.assign(window, { innerHeight: 900 });
    try {
      await act(() => {
        popover.value = { kind: `params`, id: `deploy`, x: 0, y: 880 };
      });
      const menu = root.querySelector<HTMLElement>(`.wf-map-menu`);
      expect([parseFloat(menu.style.top), parseFloat(menu.style.maxHeight)]).to.deep.equal([564, 320]);
      await act(() => {
        popover.value = { kind: `params`, id: `deploy`, x: 0, y: 200 };
      });
      expect([parseFloat(menu.style.top), parseFloat(menu.style.maxHeight)]).to.deep.equal([200, 684]);
      Object.assign(window, { innerHeight: 300 });
      await act(() => {
        popover.value = { kind: `params`, id: `deploy`, x: 0, y: 280 };
      });
      expect([parseFloat(menu.style.top), parseFloat(menu.style.maxHeight)]).to.deep.equal([16, 268]);
      Object.assign(window, { innerHeight: 900 });
      await act(() => {
        details.value = { ...details.value, ci: { ...details.value.ci, error_html: `<p>Unknown key</p>` } };
        popover.value = { kind: `error`, id: `ci`, x: 0, y: 880 };
      });
      const error = root.querySelector<HTMLElement>(`.wf-map-menu`);
      expect([error.textContent, parseFloat(error.style.top), parseFloat(error.style.maxHeight)]).to.deep.equal([`Unknown key`, 564, 320]);
    } finally {
      Object.assign(window, { innerHeight: real });
    }
  });

  test(`shows nothing for a pipeline without parameters`, async () => {
    await act(() => {
      popover.value = { kind: `params`, id: `ci`, x: 0, y: 0 };
    });
    expect(root.querySelector(`.wf-map-menu`)).to.equal(null);
  });
});
