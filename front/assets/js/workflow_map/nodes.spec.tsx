import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import { JSX, render } from "preact";
import { act } from "preact/test-utils";

import { CardBar, CardMeta, EdgeKey, EdgeTag, GroupList, PipelineHead, build, edgeLook, laidOut, openPipelines, target } from "./map";
import { GROUP_ROWS, MIN_OPEN_W, MapLayout, groupOf } from "./layout";
import { ApiPipelineDetail, Status } from "./model";
import { details, now, popover, query, resetState, selected, tree, workflow } from "./store";

const pipeline = (id: string, parent_id: string | null, result = `PASSED`, parameters: Record<string, string> = {}) => ({
  id,
  name: parent_id ? `Deploy` : `Build & test`,
  yaml_file: `.semaphore/${id}.yml`,
  state: `DONE`,
  result,
  result_reason: null,
  parameters: Object.entries(parameters).map(([name, value]) => ({ name, value })),
  parent_id,
  trigger: parent_id ? `PROMOTION` : `INITIAL_WORKFLOW`,
  triggerer: null,
  switch_id: null,
  created_at: Number(id.replace(/\D/g, ``) || 0),
  running_at: 1,
  done_at: 2,
  stop_url: null,
  rebuild_url: null,
});

const job = (id: string, status: Status) => ({ id, name: id, status, started_at: 1, finished_at: 2, reused: false });

const detail = (id: string, runs: string[], { unit = `passed`, after = null }: { unit?: Status, after?: Status | null, } = {}): ApiPipelineDetail => ({
  id,
  state: `DONE`,
  result: `PASSED`,
  error_html: null,
  init_job: null,
  done: true,
  promotions: runs.length
    ? [{ name: `Deploy`, trigger_url: `#`, can_promote: true, deployment: null, parameters: [], events: runs.map((r, i) => ({ pipeline_id: r, processed: true, result: `PASSED`, auto: false, triggered_at: i, author: `Ana Novak` })) }]
    : [],
  blocks: [{ name: `Unit`, dependencies: [], jobs: [job(`${id}-jest`, unit)] }],
  after_jobs: after ? [job(`${id}-cleanup`, after)] : [],
});

describe(`map node parts`, () => {
  let root: HTMLElement;
  const show = (node: JSX.Element) => act(() => render(node, root));
  const pipelineOf = (id: string) => workflow.value.pipelineById.get(id);
  const counts = (selector: string) => [...root.querySelectorAll(`${selector} .wf-map-count`)].map((c) => c.getAttribute(`title`));

  beforeEach(() => {
    resetState(`ci`);
    root = document.createElement(`div`);
    document.body.appendChild(root);
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    tree.value = null;
    details.value = {};
    openPipelines.value = new Set();
  });

  test(`an open pipeline's header counts the failed jobs of its run, not of its after pipeline`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null)] };
    details.value = { ci: detail(`ci`, [], { after: `failed` }) };
    await show(<PipelineHead p={pipelineOf(`ci`)} at={{ x: 0, y: 0 }} w={1000}/>);
    expect(root.querySelector(`.wf-map-pipeline-head`)).to.not.equal(null);
    expect(counts(`.wf-map-pipeline-head`)).to.deep.equal([]);

    details.value = { ci: detail(`ci`, [], { unit: `failed`, after: `failed` }) };
    await show(<PipelineHead p={pipelineOf(`ci`)} at={{ x: 0, y: 0 }} w={1000}/>);
    expect(counts(`.wf-map-pipeline-head`)).to.deep.equal([`1 failed`]);
  });

  test(`a collapsed card counts the failed jobs of its run, and marks a failed after pipeline apart with its own count`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null)] };
    const card = async (d: ApiPipelineDetail) => {
      details.value = { ci: d };
      await show(<CardMeta p={pipelineOf(`ci`)}/>);
      const mark = root.querySelector(`.wf-map-after-mark`);
      return [counts(`.wf-map-card-meta`), mark && [mark.querySelector(`.material-symbols-outlined`)?.textContent, mark.textContent, mark.getAttribute(`aria-label`)]];
    };
    expect(await card(detail(`ci`, [], { after: `failed` }))).to.deep.equal([[], [`warning`, `warning1`, `After pipeline: 1 failed job`]]);
    expect(await card(detail(`ci`, [], { unit: `failed`, after: `failed` }))).to.deep.equal([[`1 failed`], [`warning`, `warning1`, `After pipeline: 1 failed job`]]);
    expect(await card(detail(`ci`, [], { unit: `failed`, after: `passed` }))).to.deep.equal([[`1 failed`], null]);
    expect(await card({ ...detail(`ci`, []), after_jobs: [job(`a1`, `failed`), job(`a2`, `failed`), job(`a3`, `passed`)] })).to.deep.equal([[], [`warning`, `warning2`, `After pipeline: 2 failed jobs`]]);
    expect(await card({ ...detail(`ci`, []), after_jobs: [job(`a1`, `failed`), job(`a2`, `running`)] })).to.deep.equal([[], null]);
    expect(await card({ ...detail(`ci`, []), after_jobs: [job(`a1`, `failed`), job(`a2`, `pending`)] })).to.deep.equal([[], null]);
    query.value = `cleanup`;
    expect(await card(detail(`ci`, [], { after: `failed` }))).to.deep.equal([[], null]);
  });

  test(`a collapsed card's status bar shows the jobs of its run, not of its after pipeline`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null)] };
    const bar = async (d: ApiPipelineDetail) => {
      details.value = { ci: d };
      await show(<CardBar p={pipelineOf(`ci`)}/>);
      return root.querySelector(`.wf-map-bar`).getAttribute(`aria-label`);
    };
    expect(await bar(detail(`ci`, [], { after: `failed` }))).to.equal(`1 passed`);
    expect(await bar(detail(`ci`, [], { unit: `failed`, after: `passed` }))).to.equal(`1 failed`);
  });

  test(`an open run in a frame is titled with its number in the promotion, whatever its pipeline is named`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), { ...pipeline(`run1`, `ci`), name: `Deploy api` }, { ...pipeline(`run2`, `ci`), name: `Deploy web` }] };
    details.value = { ci: detail(`ci`, [`run1`, `run2`]), run1: detail(`run1`, []), run2: detail(`run2`, []) };
    const title = async (id: string) => {
      await show(<PipelineHead p={pipelineOf(id)} at={{ x: 0, y: 0 }} w={1000}/>);
      return root.querySelector(`.wf-map-title`).textContent;
    };
    expect(await title(`run1`)).to.equal(`Deploy api#1`);
    expect(await title(`run2`)).to.equal(`Deploy web#2`);
  });

  test(`a closed card shows its block and job count, never its parameters, and an open pipeline shows them in its header with a button that opens them in full, even when there are only one or two`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`, `PASSED`, { IMAGE: `base-2`, CHANNEL: `beta`, EMPTY: `` })] };
    details.value = { ci: detail(`ci`, [`run1`]), run1: detail(`run1`, []) };
    await show(<CardMeta p={pipelineOf(`run1`)}/>);
    expect(root.querySelector(`.wf-map-card-meta`).textContent).to.include(`1 block · 1 job`);
    expect(root.textContent).to.not.include(`beta`);

    await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }} w={1000}/>);
    expect(root.querySelector(`.wf-map-pipeline-params`).textContent).to.equal(`CHANNEL=betaIMAGE=base-2all`);
    expect(root.querySelector(`.wf-map-pipeline-params .wf-map-params-list`).getAttribute(`title`)).to.equal(`CHANNEL=beta\nIMAGE=base-2`);
    const all = root.querySelector<HTMLButtonElement>(`.wf-map-pipeline-params button.wf-map-params-more`);
    expect([all.textContent, all.getAttribute(`aria-label`), all.getAttribute(`aria-haspopup`)]).to.deep.equal([`all`, `Show all parameters`, `dialog`]);
    await act(() => all.click());
    expect([popover.value?.kind, popover.value?.id]).to.deep.equal([`params`, `run1`]);
    await act(() => {
      popover.value = null;
    });

    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`, `PASSED`, { URL: `https://registry.example.com/platform/backend/images/api-server-with-a-long-name` })] };
    await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }} w={1000}/>);
    expect(root.querySelector(`.wf-map-pipeline-params button.wf-map-params-more`).textContent).to.equal(`all`);

    await show(<PipelineHead p={pipelineOf(`ci`)} at={{ x: 0, y: 0 }} w={1000}/>);
    expect(root.querySelector(`.wf-map-pipeline-params`)).to.equal(null);
  });

  test(`an open run of a promotion group shows first in its header the parameters that differ between the group's runs`, async () => {
    const same = { A_FLAG: `on`, B_MODE: `fast` };
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`, `PASSED`, { ...same, TAG: `v1` }), pipeline(`run2`, `ci`, `PASSED`, { ...same, TAG: `v2` })] };
    details.value = { ci: detail(`ci`, [`run1`, `run2`]) };
    await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }} w={1000}/>);
    expect([...root.querySelectorAll(`.wf-map-param`)].map((e) => e.textContent)).to.deep.equal([`TAG=v1`, `A_FLAG=on`]);
  });

  test(`puts the parameter with the shorter values first when two differ equally often between the runs`, async () => {
    const run = (id: string, v: string) => pipeline(id, `ci`, `PASSED`, { IMAGE: `registry.example.com/images/node:${v}`, VERSION: v, OS: `linux` });
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), run(`run1`, `22.21.0`), run(`run2`, `24.11.0`)] };
    details.value = { ci: detail(`ci`, [`run1`, `run2`]) };
    await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }} w={1000}/>);
    expect([...root.querySelectorAll(`.wf-map-param`)].map((e) => e.textContent)).to.deep.equal([`VERSION=22.21.0`, `IMAGE=registry.example.com/images/node:22.21.0`]);
  });

  test(`a narrow open run shows one parameter in its header, so that its value has room, and counts the rest`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`, `PASSED`, { LANGUAGE: `ruby`, VERSION: `3.4.7` }), pipeline(`run2`, `ci`, `PASSED`, { LANGUAGE: `ruby`, VERSION: `3.4.8` })] };
    details.value = { ci: detail(`ci`, [`run1`, `run2`]) };
    await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }} w={MIN_OPEN_W}/>);
    expect([...root.querySelectorAll(`.wf-map-param`)].map((e) => e.textContent)).to.deep.equal([`VERSION=3.4.7`]);
    expect(root.querySelector(`button.wf-map-params-more`).textContent).to.equal(`+1 more`);
  });

  test(`an open run shows a second parameter in its header only when the file name, the stop reason and the buttons beside it leave room for both`, async () => {
    const params = { ENVIRONMENT: `staging-eu`, VERSION: `1.4.2` };
    const narrowest = async (change: object, runs: string[] = []) => {
      const run = { ...pipeline(`run1`, `ci`, `PASSED`, params), yaml_file: `deploy.yml`, ...change };
      tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), run] };
      details.value = { ci: detail(`ci`, [`run1`]), run1: { ...detail(`run1`, runs), result: run.result } };
      let [one, two] = [300, 1500];
      while (two - one > 5) {
        const w = (one + two) / 2;
        await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }} w={w}/>);
        root.querySelectorAll(`.wf-map-param`).length === 2 ? (two = w) : (one = w);
      }
      return two;
    };
    const bare = await narrowest({});
    const wider = async (change: object, runs?: string[]) => (await narrowest(change, runs)) - bare;
    expect(bare).to.be.within(460, 520);
    expect(await wider({ yaml_file: `deploy-to-production-europe.yml` })).to.be.within(120, 150);
    expect(await wider({ yaml_file: `x`.repeat(300) })).to.be.within(120, 250);
    expect(await wider({ stop_url: `#` })).to.be.within(43, 56);
    expect(await wider({ rebuild_url: `#` })).to.be.within(84, 97);
    expect(await wider({}, [`run2`])).to.be.within(74, 87);
    expect(await wider({ result: `STOPPED`, result_reason: `USER` })).to.be.within(122, 140);
    expect(await wider({ parameters: [...Object.entries(params), [`ZONE`, `b`]].map(([name, value]) => ({ name, value })) })).to.be.within(20, 40);
  });

  test(`an open pipeline with many parameters shows the first two in its header, all of them on hover, and a button with a count of the rest that opens the full list`, async () => {
    const url = `https://registry.example.com/platform/backend/images/api-server`;
    const seven = { TAG: `v2`, URL: url, REGION: `eu`, REPLICAS: `3`, FLAGS: `a,b`, DRY_RUN: `false`, CHANNEL: `#releases` };
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`, `PASSED`, seven)] };
    details.value = { ci: detail(`ci`, [`run1`]), run1: detail(`run1`, []) };
    await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }} w={1000}/>);
    const params = root.querySelector(`.wf-map-pipeline-params`);
    expect([...params.querySelectorAll(`.wf-map-param`)].map((e) => e.textContent)).to.deep.equal([`CHANNEL=#releases`, `DRY_RUN=false`]);
    expect([...params.querySelectorAll(`.wf-map-param`)].map((e) => [...e.children].map((c) => [c.className, c.textContent]))).to.deep.equal([
      [[`wf-map-param-name`, `CHANNEL`], [`wf-map-param-eq`, `=`], [`wf-map-param-value`, `#releases`]],
      [[`wf-map-param-name`, `DRY_RUN`], [`wf-map-param-eq`, `=`], [`wf-map-param-value`, `false`]],
    ]);
    expect(params.querySelector(`.wf-map-params-list`).getAttribute(`title`).split(`\n`)).to.deep.equal([`CHANNEL=#releases`, `DRY_RUN=false`, `FLAGS=a,b`, `REGION=eu`, `REPLICAS=3`, `TAG=v2`, `URL=${url}`]);
    expect(params.hasAttribute(`title`)).to.equal(false);
    const more = params.querySelector<HTMLButtonElement>(`button.wf-map-params-more`);
    expect([more.textContent, more.getAttribute(`aria-haspopup`), more.getAttribute(`aria-expanded`)]).to.deep.equal([`+5 more`, `dialog`, `false`]);
    let bubbled = false;
    root.addEventListener(`click`, () => (bubbled = true));
    await act(() => more.click());
    expect([popover.value?.kind, popover.value?.id, bubbled]).to.deep.equal([`params`, `run1`, false]);
    expect(more.getAttribute(`aria-expanded`)).to.equal(`true`);
    await act(() => more.click());
    expect(popover.value).to.equal(null);
  });

  describe(`a group of the runs of one promotion`, () => {
    const runs = () => {
      tree.value = {
        root_pipeline_id: `ci`,
        pipelines: [
          pipeline(`ci`, null),
          { ...pipeline(`run1`, `ci`, `PASSED`, { REGION: `eu-west` }), name: `Deploy api`, created_at: 1000 },
          { ...pipeline(`run2`, `ci`, `FAILED`, { REGION: `us-east` }), name: `Deploy web`, created_at: 2000 },
          { ...pipeline(`run3`, `ci`), name: `Deploy`, created_at: 3000 },
        ],
      };
      const events = [
        { pipeline_id: `run3`, processed: true, result: `PASSED`, auto: true, triggered_at: 3000, author: null },
        { pipeline_id: `run2`, processed: true, result: `PASSED`, auto: false, triggered_at: 2000, author: `Luka Horvat` },
        { pipeline_id: `run1`, processed: true, result: `PASSED`, auto: false, triggered_at: 1000, author: `Ana Novak`, author_avatar: `https://avatars.example.com/ana.png` },
      ];
      details.value = { ci: { ...detail(`ci`, []), promotions: [{ name: `Deploy`, trigger_url: `#`, can_promote: true, deployment: null, parameters: [], events }] } };
      now.value = 3000 + 2 * 3600;
      return groupOf(pipelineOf(`run1`));
    };
    const rows = () => [...root.querySelectorAll<HTMLElement>(`.wf-map-group-row`)];
    const lines = (e: Element) => [...e.querySelectorAll(`.wf-map-param-line`)].map((l) => [...l.children].map((c) => c.textContent).join(` `));

    test(`lists each run with its name, number, when and who`, async () => {
      const g = runs();
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map((r) => [r.querySelector(`.wf-map-title`).textContent, r.querySelector(`.wf-map-group-ago`).textContent])).to.deep.equal([
        [`Deploy#3`, `2h ago`],
        [`Deploy web#2`, `2h ago`],
        [`Deploy api#1`, `2h ago`],
      ]);
      const who = rows().map((r) => r.querySelector(`.wf-map-avatar`));
      expect(who.map((a) => [a.tagName, a.getAttribute(`aria-label`) ?? a.getAttribute(`alt`), a.textContent])).to.deep.equal([
        [`SPAN`, `auto-promoted`, `bolt`],
        [`SPAN`, `Luka Horvat`, `LH`],
        [`IMG`, `Ana Novak`, ``],
      ]);
      expect(who[2].getAttribute(`src`)).to.equal(`https://avatars.example.com/ana.png`);
      expect(rows()[1].className).to.include(`failed`);
      expect(rows()[1].dataset.tippyContent).to.match(/^Run #2 · by Luka Horvat · /);
    });

    test(`shows a run's parameters under its name, one per line and at most three, the ones with the most different values first, and counts the rest on a button beside the row`, async () => {
      const plain = runs();
      await show(<GroupList id={plain.id} promotion={plain.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map(lines)).to.deep.equal([[], [`REGION us-east`], [`REGION eu-west`]]);
      expect([...root.querySelectorAll(`li`)].map((li) => li.style.height)).to.deep.equal([28, 47, 47].map((h) => `${h}px`));

      const params = (DRY_RUN: string, REGION: string) => ({ APP: `api`, CLUSTER: `main`, DRY_RUN, REGION });
      tree.value = {
        ...tree.value,
        pipelines: [
          pipeline(`ci`, null),
          { ...pipeline(`run1`, `ci`, `PASSED`, params(`false`, `eu-west`)), created_at: 1000 },
          { ...pipeline(`run2`, `ci`, `PASSED`, params(`true`, `us-east`)), created_at: 2000 },
          { ...pipeline(`run3`, `ci`, `PASSED`, params(`false`, `ap-south`)), created_at: 3000 },
        ],
      };
      const g = groupOf(pipelineOf(`run1`));
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map(lines)).to.deep.equal([
        [`REGION ap-south`, `DRY_RUN false`, `APP api`],
        [`REGION us-east`, `DRY_RUN true`, `APP api`],
        [`REGION eu-west`, `DRY_RUN false`, `APP api`],
      ]);
      expect([...root.querySelectorAll(`li`)].map((li) => li.style.height)).to.deep.equal([81, 81, 81].map((h) => `${h}px`));
      expect(rows().map((r) => r.nextElementSibling.textContent)).to.deep.equal([`+1 more`, `+1 more`, `+1 more`]);
      expect(rows()[1].dataset.tippyContent).to.not.include(`=`);
      expect(root.querySelector(`[title]`)).to.equal(null);
    });

    test(`numbers the runs in the order they are listed, also when several started in the same second`, async () => {
      const ids = [`run1`, `run2`, `run3`];
      tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), ...ids.map((id) => ({ ...pipeline(id, `ci`), created_at: 1000 }))] };
      details.value = { ci: detail(`ci`, [...ids].reverse()) };
      const g = groupOf(pipelineOf(`run1`));
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map((r) => r.querySelector(`.wf-map-attempt`).textContent)).to.deep.equal([`#3`, `#2`, `#1`]);
    });

    test(`makes the names' column as wide as the longest name shown on any row of the group, up to the point where a value would have less than 20 characters`, async () => {
      const width = async (...all: Record<string, string>[]) => {
        tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), ...all.map((params, i) => pipeline(`run${i}`, `ci`, `PASSED`, params))] };
        details.value = { ci: detail(`ci`, all.map((_, i) => `run${i}`)) };
        const g = groupOf(pipelineOf(`run0`));
        await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
        return [...new Set([...root.querySelectorAll<HTMLElement>(`.wf-map-param-name`)].map((n) => n.style.width))];
      };
      expect(await width({ OS: `linux` }, { OS: `linux`, VERSION: `1` })).to.deep.equal([`calc(7ch + .5px)`]);
      expect(await width({ A: `1`, B: `1`, C: `1`, HIDDEN_BEHIND_THE_COUNT: `1` }, { A: `2`, B: `2`, C: `2` })).to.deep.equal([`calc(1ch + .5px)`]);
      expect(await width({ [`N`.repeat(27)]: `1` }, {})).to.deep.equal([`calc(27ch + .5px)`]);
      expect(await width({ [`N`.repeat(40)]: `1` }, {})).to.deep.equal([`calc(27ch + .5px)`]);
    });

    test(`offers all parameters of a run with three or fewer only when a name or a value does not fit on its line`, async () => {
      const button = async (params: Record<string, string>) => {
        tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run0`, `ci`, `PASSED`, params), pipeline(`run1`, `ci`)] };
        details.value = { ci: detail(`ci`, [`run0`, `run1`]) };
        const g = groupOf(pipelineOf(`run0`));
        await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
        return [...root.querySelectorAll(`.wf-map-group-rows .wf-map-params-more`)].map((b) => [b.textContent, b.getAttribute(`aria-label`)]);
      };
      const all = [[`all`, `Show all parameters`]];
      expect(await button({ TAG: `v`.repeat(44) })).to.deep.equal([]);
      expect(await button({ TAG: `v`.repeat(45) })).to.deep.equal(all);
      expect(await button({ TAG: `版`.repeat(22) })).to.deep.equal([]);
      expect(await button({ TAG: `版`.repeat(23) })).to.deep.equal(all);
      expect(await button({ [`N`.repeat(27)]: `v`.repeat(20) })).to.deep.equal([]);
      expect(await button({ [`N`.repeat(28)]: `v` })).to.deep.equal(all);
      expect(await button({ A: `1`, B: `2`, C: `3`, D: `4` })).to.deep.equal([[`+1 more`, `+1 more parameters`]]);
    });

    test(`marks a run whose failed jobs were rerun, with how the latest rerun went`, async () => {
      const g = runs();
      const rerun = (id: string, parent: string, result: string, at: number) => ({ ...pipeline(id, parent, result), trigger: `PIPELINE_PARTIAL_RERUN`, created_at: at });
      tree.value = { ...tree.value, pipelines: [...tree.value.pipelines, rerun(`rr0`, `run2`, `STOPPED`, 2400), rerun(`rr1`, `run2`, `FAILED`, 2500), rerun(`rr2`, `rr1`, `PASSED`, 2600), pipeline(`next4`, `run3`)] };
      await show(<GroupList id={g.id} promotion={groupOf(pipelineOf(`run1`)).promotion} at={{ x: 0, y: 0 }}/>);
      const marks = rows().map((r) => r.querySelector<HTMLElement>(`.wf-map-rerun-mark`));
      expect(marks.map((m) => m?.getAttribute(`aria-label`) ?? null)).to.deep.equal([null, `Failed jobs rerun: passed`, null]);
      expect(marks[1].querySelector(`.material-symbols-outlined`).textContent).to.equal(`replay`);
      expect(marks[1].querySelector(`.wf-map-icon`).getAttribute(`aria-label`)).to.equal(`Passed`);
      expect(marks[1].hasAttribute(`data-tippy-content`)).to.equal(false);
      expect(rows()[1].dataset.tippyContent).to.match(/^Run #2 · by Luka Horvat · .+ · Failed jobs rerun: passed$/);
      expect(rows()[0].dataset.tippyContent).to.not.include(`rerun`);
      expect(rows().map((r) => r.querySelector(`.wf-map-title`).textContent)).to.deep.equal([`Deploy#3`, `Deploy web#2`, `Deploy api#1`]);

      tree.value = { ...tree.value, pipelines: tree.value.pipelines.filter((p) => p.id !== `rr2`) };
      await show(<GroupList id={g.id} promotion={groupOf(pipelineOf(`run1`)).promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows()[1].querySelector(`.wf-map-rerun-mark`).getAttribute(`aria-label`)).to.equal(`Failed jobs rerun: failed`);
      expect(rows()[1].querySelector(`.wf-map-rerun-mark .wf-map-icon`).getAttribute(`aria-label`)).to.equal(`Failed`);
    });

    test(`takes the newest rerun of all, also when an older rerun was rerun again after a newer one`, async () => {
      const g = runs();
      const rerun = (id: string, parent: string, result: string, at: number) => ({ ...pipeline(id, parent, result), trigger: `PIPELINE_PARTIAL_RERUN`, created_at: at });
      tree.value = { ...tree.value, pipelines: [...tree.value.pipelines, rerun(`rrA`, `run2`, `FAILED`, 2400), rerun(`rrB`, `run2`, `FAILED`, 2500), rerun(`rrA2`, `rrA`, `PASSED`, 2700)] };
      await show(<GroupList id={g.id} promotion={groupOf(pipelineOf(`run1`)).promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows()[1].querySelector(`.wf-map-rerun-mark`).getAttribute(`aria-label`)).to.equal(`Failed jobs rerun: passed`);
    });

    test(`is marked by a group icon, not the rocket, and offers a filter in place of a run count`, async () => {
      const g = runs();
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(root.querySelector(`.wf-map-group-icon`).textContent).to.equal(`stacks`);
      expect(root.textContent).to.not.include(`rocket_launch`);
      expect(root.textContent).to.not.match(/\d runs/);
      const filter = root.querySelector<HTMLButtonElement>(`.wf-map-group-filter`);
      expect(filter.textContent).to.equal(`searchFilter runs`);
      expect(filter.dataset.tippyContent).to.equal(`Filters the runs by name, parameter or person`);
      await act(() => filter.click());
      expect(popover.value).to.include({ kind: `runs`, id: g.id });
    });

    test(`shows the newest runs up to a limit and offers the whole list in place of the filter, keeping an opened older run`, async () => {
      const n = GROUP_ROWS + 2;
      const ids = Array.from({ length: n }, (_, i) => `run${i + 1}`);
      tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), ...ids.map((id) => pipeline(id, `ci`))] };
      details.value = { ci: detail(`ci`, ids) };
      const g = groupOf(pipelineOf(`run1`));
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map((r) => r.querySelector(`.wf-map-attempt`).textContent)).to.deep.equal(ids.slice(2).reverse().map((id) => `#${id.slice(3)}`));
      expect(root.querySelector(`.wf-map-group-filter`).textContent).to.equal(`searchShow all ${n} runs`);

      openPipelines.value = new Set([`run1`]);
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map((r) => r.querySelector(`.wf-map-attempt`).textContent).slice(-2)).to.deep.equal([`#3`, `#1`]);
      openPipelines.value = new Set();
    });

    test(`dims the lines of the runs a search does not match`, async () => {
      runs();
      details.value = { ...details.value, run1: detail(`run1`, []), run2: detail(`run2`, []), run3: detail(`run3`, []) };
      const g = groupOf(pipelineOf(`run1`));
      query.value = `web`;
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map((r) => r.classList.contains(`dim`))).to.deep.equal([true, false, true]);
      query.value = ``;
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      expect(rows().map((r) => r.classList.contains(`dim`))).to.deep.equal([false, false, false]);
    });

    test(`opens a run on its own when its line is clicked, and closes it on a second click`, async () => {
      const g = runs();
      await show(<GroupList id={g.id} promotion={g.promotion} at={{ x: 0, y: 0 }}/>);
      await act(() => {
        rows()[1].click();
      });
      expect([...openPipelines.value]).to.deep.equal([`run2`]);
      expect(selected.value).to.equal(`run2`);
      expect(rows()[1].getAttribute(`aria-expanded`)).to.equal(`true`);
      await act(() => {
        rows()[1].dispatchEvent(new KeyboardEvent(`keydown`, { key: `Enter`, bubbles: true }));
      });
      expect([...openPipelines.value]).to.deep.equal([]);
    });

    test(`closing an opened run from its own header keeps the group in place, since the run's own box goes away`, async () => {
      const g = runs();
      const box = { x: 40, y: 120, w: 340, h: 118 };
      laidOut.current = { pipelines: new Map(), blocks: new Map(), routes: new Map(), labels: new Map(), groups: new Map([[g.id, box]]) };
      openPipelines.value = new Set([`run2`, `ci`]);
      await show(<PipelineHead p={pipelineOf(`run2`)} at={{ x: 500, y: 300 }} w={1000}/>);
      await act(() => root.querySelector<HTMLButtonElement>(`.wf-map-collapse`).click());
      expect(target).to.deep.equal({ id: g.id, how: `keep`, at: box });
      expect([...openPipelines.value]).to.deep.equal([`ci`]);

      await show(<PipelineHead p={pipelineOf(`ci`)} at={{ x: 10, y: 20 }} w={1000}/>);
      await act(() => root.querySelector<HTMLButtonElement>(`.wf-map-collapse`).click());
      expect(target).to.deep.equal({ id: `ci`, how: `keep`, at: { x: 10, y: 20 } });
      laidOut.current = null;
    });
  });

  describe(`the lines between pipelines`, () => {
    const box = { x: 0, y: 0, w: 300, h: 72, open: false };
    const layoutOf = (ids: string[], groups: string[] = []) =>
      ({ pipelines: new Map(ids.map((id) => [id, box])), blocks: new Map(), routes: new Map(), labels: new Map(), groups: new Map(groups.map((g) => [g, box])) }) as MapLayout;
    const promos = (ids: string[], groups: string[] = []) =>
      build(workflow.value, layoutOf(ids, groups))
        .edges.filter((e) => String(e.className).startsWith(`promo`))
        .map((e) => [e.id, e.className, (e.data as { kind?: string, }).kind ?? null, (e.data as { label?: string, }).label ?? null]);

    test(`say how each run started: promoted by a person, automatically, or a rerun of failed jobs`, () => {
      tree.value = {
        root_pipeline_id: `ci`,
        pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`), { ...pipeline(`auto1`, `run1`), trigger: `AUTO_PROMOTION` }, { ...pipeline(`rerun1`, `run1`), trigger: `PIPELINE_PARTIAL_RERUN` }],
      };
      const run1 = detail(`run1`, [`auto1`]);
      run1.promotions[0].events[0] = { ...run1.promotions[0].events[0], auto: true, author: null };
      details.value = { ci: detail(`ci`, [`run1`]), run1, auto1: detail(`auto1`, []), rerun1: detail(`rerun1`, []) };
      expect(promos([`ci`, `run1`, `auto1`, `rerun1`])).to.have.deep.members([
        [`ci=>run1`, `promo manual`, `manual`, `by Ana Novak`],
        [`run1=>auto1`, `promo auto`, `auto`, `auto-promoted`],
        [`run1=>rerun1`, `promo rerun`, `rerun`, `partial rerun`],
      ]);
    });

    test(`give the line into a group the group's kind, and none to the line from a group's row to the run opened from it`, () => {
      tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`), pipeline(`run2`, `ci`)] };
      details.value = { ci: detail(`ci`, [`run1`, `run2`]), run1: detail(`run1`, []), run2: detail(`run2`, []) };
      expect(promos([`ci`, `run1`], [`group:ci:Deploy`])).to.have.deep.members([
        [`ci=>group:ci:Deploy`, `promo manual`, `manual`, `by Ana Novak`],
        [`group:ci:Deploy=>run1`, `promo opened`, null, null],
      ]);
    });

    test(`colour a line by how its target is doing, end it in an arrow of that colour, and leave its dash alone`, () => {
      tree.value = {
        root_pipeline_id: `ci`,
        pipelines: [pipeline(`ci`, null), { ...pipeline(`run1`, `ci`), state: `RUNNING` }, { ...pipeline(`run2`, `ci`), state: `QUEUING` }, pipeline(`run3`, `ci`, `FAILED`)],
      };
      expect(edgeLook(`manual`, `run1`)).to.deep.equal({ className: `wf-map-edge-running`, markerEnd: `url(#wf-map-arrow-running)` });
      expect(edgeLook(`auto`, `run2`)).to.deep.equal({ className: `wf-map-edge-queued`, markerEnd: `url(#wf-map-arrow-queued)` });
      expect(edgeLook(`rerun`, `run3`)).to.deep.equal({ className: `wf-map-edge-failed`, markerEnd: `url(#wf-map-arrow-failed)` });
      expect(edgeLook(`manual`, `ci`)).to.deep.equal({ className: `wf-map-edge-done`, markerEnd: `url(#wf-map-arrow-done)` });
      expect(edgeLook(undefined, `run1`)).to.deep.equal({ className: `wf-map-edge-running`, markerEnd: undefined });
    });

    test(`start a line's tag with an icon for how the run started`, async () => {
      const tag = async (kind?: `manual` | `auto` | `rerun`) => {
        await show(<EdgeTag kind={kind} label="x"/>);
        return root.querySelector(`.wf-map-edge-kind`)?.textContent ?? null;
      };
      expect([await tag(`manual`), await tag(`auto`), await tag(`rerun`), await tag()]).to.deep.equal([`person`, `bolt`, `replay`, null]);
      expect(root.querySelector(`.wf-map-name`).textContent).to.include(`x`);
    });

    test(`keep the legend behind a button, and define one arrow per status colour`, async () => {
      await show(<EdgeKey/>);
      expect([...root.querySelectorAll(`marker`)].map((m) => m.id)).to.deep.equal([`wf-map-arrow-done`, `wf-map-arrow-failed`, `wf-map-arrow-running`, `wf-map-arrow-queued`]);
      const button = root.querySelector(`button`);
      expect(button.getAttribute(`aria-expanded`)).to.equal(`false`);
      expect(root.querySelector(`.wf-map-legend`)).to.equal(null);
      await act(() => button.click());
      expect(button.getAttribute(`aria-expanded`)).to.equal(`true`);
      expect([...root.querySelectorAll(`.wf-map-legend-row`)].map((r) => r.textContent)).to.deep.equal([
        `Promoted by a person`,
        `Promoted automatically`,
        `Rerun of failed jobs`,
        `Run opened from a group`,
        `Line colour: failed / running / queued`,
      ]);
    });
  });
});
