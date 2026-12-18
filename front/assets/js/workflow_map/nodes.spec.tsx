import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import { JSX, render } from "preact";
import { act } from "preact/test-utils";

import { CardMeta, FrameHead, PipelineHead } from "./map";
import { groupOf } from "./layout";
import { ApiPipelineDetail, Status } from "./model";
import { details, resetState, tree, workflow } from "./store";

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

  test(`a closed run in a frame shows its parameter values in place of its block count, and a lone run does not`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`, `PASSED`, { IMAGE: `base-2`, CHANNEL: `beta`, EMPTY: `` }), pipeline(`run2`, `ci`)] };
    details.value = { ci: detail(`ci`, [`run1`, `run2`]), run1: detail(`run1`, []), run2: detail(`run2`, []) };
    await show(<CardMeta p={pipelineOf(`run1`)}/>);
    expect(root.querySelector(`.wf-map-card-params`).textContent).to.equal(`beta · base-2`);
    expect(root.querySelector(`.wf-map-card-params`).getAttribute(`title`)).to.equal(`CHANNEL=beta IMAGE=base-2`);

    details.value = { ci: detail(`ci`, [`run1`]), run1: detail(`run1`, []) };
    await show(<CardMeta p={pipelineOf(`run1`)}/>);
    expect(root.querySelector(`.wf-map-card-params`)).to.equal(null);
    expect(root.querySelector(`.wf-map-card-meta`).textContent).to.include(`1 block · 1 job`);
  });

  test(`a frame counts its failed runs and says how many runs it holds`, async () => {
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, null), pipeline(`run1`, `ci`), pipeline(`run2`, `ci`, `FAILED`), pipeline(`run3`, `ci`, `STOPPED`)] };
    details.value = { ci: detail(`ci`, [`run1`, `run2`, `run3`]) };
    await show(<FrameHead id="group:ci:Deploy" promotion={groupOf(pipelineOf(`run1`)).promotion}/>);
    expect(root.querySelector(`.wf-map-frame-name`).textContent).to.equal(`Deploy`);
    expect(counts(`.wf-map-frame-head`)).to.deep.equal([`1 failed`]);
    expect(root.querySelector(`.wf-map-frame-runs`).textContent).to.equal(`3 runs ▾`);
  });
});
