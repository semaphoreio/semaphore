import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import { JSX, render } from "preact";
import { act } from "preact/test-utils";

import { CardBar, CardMeta, GroupList, PipelineHead, openPipelines } from "./map";
import { groupOf } from "./layout";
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
    await show(<PipelineHead p={pipelineOf(`ci`)} at={{ x: 0, y: 0 }}/>);
    expect(root.querySelector(`.wf-map-pipeline-head`)).to.not.equal(null);
    expect(counts(`.wf-map-pipeline-head`)).to.deep.equal([]);

    details.value = { ci: detail(`ci`, [], { unit: `failed`, after: `failed` }) };
    await show(<PipelineHead p={pipelineOf(`ci`)} at={{ x: 0, y: 0 }}/>);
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
      await show(<PipelineHead p={pipelineOf(id)} at={{ x: 0, y: 0 }}/>);
      return root.querySelector(`.wf-map-title`).textContent;
    };
    expect(await title(`run1`)).to.equal(`Deploy api#1`);
    expect(await title(`run2`)).to.equal(`Deploy web#2`);
  });

  test(`a closed card shows its block and job count, never its parameters, and an open pipeline shows them in its header`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`, `PASSED`, { IMAGE: `base-2`, CHANNEL: `beta`, EMPTY: `` })] };
    details.value = { ci: detail(`ci`, [`run1`]), run1: detail(`run1`, []) };
    await show(<CardMeta p={pipelineOf(`run1`)}/>);
    expect(root.querySelector(`.wf-map-card-meta`).textContent).to.include(`1 block · 1 job`);
    expect(root.textContent).to.not.include(`beta`);

    await show(<PipelineHead p={pipelineOf(`run1`)} at={{ x: 0, y: 0 }}/>);
    expect(root.querySelector(`.wf-map-pipeline-params`).textContent).to.equal(`CHANNEL=betaIMAGE=base-2`);
    expect(root.querySelector(`.wf-map-pipeline-params`).getAttribute(`title`)).to.equal(`CHANNEL=beta IMAGE=base-2`);

    await show(<PipelineHead p={pipelineOf(`ci`)} at={{ x: 0, y: 0 }}/>);
    expect(root.querySelector(`.wf-map-pipeline-params`)).to.equal(null);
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

    test(`lists one line per run with its name, number, when and who, and no parameters`, async () => {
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
      expect(root.textContent).to.not.include(`eu-west`);
      expect(root.textContent).to.not.include(`REGION`);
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
  });
});
