import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";

import { PipelineTabs, aim, openBlocks, openMatches, openPipelines, pipelineTabs, reveal } from "./map";
import { Block, Job, Pipeline, Status, Workflow } from "./model";
import { Hits, now } from "./store";

const pipeline = ({ init = false, after = false }) => {
  const p = { id: `p`, name: `Build & Test`, blocks: [], initJob: null, runningAt: 1700000000, doneAt: 1700000060, status: `passed` } as unknown as Pipeline;
  const block = (name: string, status: Status, isAfter = false) => {
    const b = { id: `p/${name}`, name, deps: [], jobs: [], pipeline: p, after: isAfter } as Block;
    b.jobs = [{ key: `${b.id}#0`, id: `job-${name}`, name, status, startedAt: 1700000100, finishedAt: 1700000105, reused: false, block: b }];
    return b;
  };
  p.blocks.push(block(`Build`, `passed`));
  if (after) p.blocks.push(block(`After pipeline`, `failed`, true));
  if (init) p.initJob = { url: `/jobs/init-1`, status: `passed`, started_at: 1699999990, finished_at: 1699999997 };
  return p;
};

describe(`the Init, Run and After tabs of an open pipeline`, () => {
  let root: HTMLElement;
  const show = (p: Pipeline) => act(() => render(<PipelineTabs p={p} at={{ x: 0, y: 0 }}/>, root));
  const tabs = () => [...root.querySelectorAll<HTMLButtonElement>(`.wf-map-tab`)];

  beforeEach(() => {
    root = document.createElement(`div`);
    document.body.appendChild(root);
  });

  afterEach(() => {
    render(null, root);
    root.remove();
    pipelineTabs.value = new Map();
    openPipelines.value = new Set();
    openBlocks.value = new Set();
    aim(null);
  });

  test(`shows no tab strip when the pipeline has only blocks`, async () => {
    await show(pipeline({}));
    expect(root.querySelector(`.wf-map-tabs`)).to.equal(null);
  });

  test(`lists the phases in run order with their status and time, the Run tab open, each with a tooltip`, async () => {
    await show(pipeline({ init: true, after: true }));
    expect(tabs().map((t) => t.querySelector(`.wf-map-tab-label`).textContent)).to.deep.equal([`Init`, `Run`, `After`]);
    expect(tabs().map((t) => t.dataset.tippyContent)).to.deep.equal([`Initialization`, `Blocks and jobs`, `After pipeline`]);
    expect(tabs().map((t) => t.getAttribute(`aria-selected`))).to.deep.equal([`false`, `true`, `false`]);
    expect(tabs().map((t) => t.querySelector(`.wf-map-icon`).getAttribute(`aria-label`))).to.deep.equal([`Passed`, `Passed`, `Failed`]);
    expect(tabs().map((t) => t.querySelector(`.wf-map-time`).textContent)).to.deep.equal([`00:07`, `01:00`, `00:05`]);
  });

  test(`marks a failed phase apart from the open one`, async () => {
    await show(pipeline({ after: true }));
    const [run, after] = tabs();
    expect([...run.classList]).to.include(`active`).and.not.include(`failed`);
    expect([...after.classList]).to.include(`failed`).and.not.include(`active`);
  });

  test(`puts a count of the failed after jobs on the After tab once the after pipeline has failed, apart from its time`, async () => {
    const p = pipeline({ init: true, after: true });
    const after = p.blocks[1];
    const fails = () => tabs().map((t) => t.querySelector(`.wf-map-tab-fails`)?.lastChild.textContent ?? null);
    after.jobs = [after.jobs[0], { ...after.jobs[0], key: `p/after#1`, status: `failed` }, { ...after.jobs[0], key: `p/after#2`, status: `passed` }];
    await show(p);
    expect(fails()).to.deep.equal([null, null, `2`]);
    const badge = tabs()[2].querySelector(`.wf-map-tab-fails`);
    expect(badge.getAttribute(`aria-label`)).to.equal(`2 failed jobs`);
    expect(badge.firstElementChild.textContent).to.equal(`warning`);
    expect(badge.firstElementChild.className).to.equal(`material-symbols-outlined`);
    expect(badge.nextElementSibling.className).to.include(`wf-map-time`);
    expect(badge.previousElementSibling.className).to.equal(`wf-map-tab-label`);

    after.jobs = [{ ...after.jobs[0], status: `passed` }];
    p.blocks[0].jobs = [{ ...p.blocks[0].jobs[0], status: `failed` }];
    await show({ ...p });
    expect(fails()).to.deep.equal([null, null, null]);

    after.jobs = [{ ...after.jobs[0], status: `running`, finishedAt: null }];
    await show({ ...p });
    expect(fails()).to.deep.equal([null, null, null]);

    after.jobs = [{ ...after.jobs[0], key: `p/after#1`, status: `failed` }, { ...after.jobs[0], key: `p/after#2`, status: `running`, finishedAt: null }];
    await show({ ...p });
    expect(fails()).to.deep.equal([null, null, null]);

    after.jobs = [{ ...after.jobs[0], key: `p/after#1`, status: `failed` }, { ...after.jobs[0], key: `p/after#2`, status: `pending`, startedAt: null, finishedAt: null }];
    await show({ ...p });
    expect(fails()).to.deep.equal([null, null, null]);
  });

  test(`opens a tab on click without selecting the pipeline, and keeps it per pipeline`, async () => {
    let selected = 0;
    root.addEventListener(`click`, () => selected++);
    await show(pipeline({ after: true }));
    await act(() => tabs()[1].click());
    expect(pipelineTabs.value.get(`p`)).to.equal(`after`);
    expect(tabs().map((t) => t.getAttribute(`aria-selected`))).to.deep.equal([`false`, `true`]);
    expect(selected).to.equal(0);
  });

  test(`moves between the tabs with the arrow keys, wrapping around, with only the open tab in the Tab order`, async () => {
    const p = pipeline({ init: true, after: true });
    await show(p);
    expect(tabs().map((t) => t.tabIndex)).to.deep.equal([-1, 0, -1]);
    const press = (key: string) =>
      act(() => {
        (document.activeElement as HTMLElement).dispatchEvent(new KeyboardEvent(`keydown`, { key, bubbles: true }));
      });
    tabs()[1].focus();
    await press(`ArrowRight`);
    await show(p);
    expect([document.activeElement, pipelineTabs.value.get(`p`)]).to.deep.equal([tabs()[2], `after`]);
    expect(tabs().map((t) => t.tabIndex)).to.deep.equal([-1, -1, 0]);
    await press(`ArrowRight`);
    expect([document.activeElement, pipelineTabs.value.get(`p`)]).to.deep.equal([tabs()[0], `init`]);
    await press(`ArrowLeft`);
    expect([document.activeElement, pipelineTabs.value.get(`p`)]).to.deep.equal([tabs()[2], `after`]);
    await press(`Enter`);
    expect(pipelineTabs.value.get(`p`)).to.equal(`after`);
  });

  test(`shows no time on the After tab before the after pipeline starts, and counts up while it runs`, async () => {
    const p = pipeline({ after: true });
    const after = p.blocks[1];
    const timeOfAfter = () => tabs()[1].querySelector(`.wf-map-time`).textContent;
    const real = now.value;
    try {
      after.jobs = [{ ...after.jobs[0], status: `pending`, startedAt: null, finishedAt: null }];
      await show(p);
      expect(timeOfAfter()).to.equal(`--:--`);
      now.value = 1700000200;
      after.jobs = [
        { ...after.jobs[0], status: `running`, startedAt: 1700000100, finishedAt: null },
        { ...after.jobs[0], key: `p/after#1`, status: `passed`, startedAt: 1700000150, finishedAt: 1700000160 },
      ];
      await show({ ...p });
      expect(timeOfAfter()).to.equal(`01:40`);
    } finally {
      now.value = real;
    }
  });

  test(`keeps counting the Run and After tabs while their next jobs wait for a machine, also after a failed after job`, async () => {
    const p = { ...pipeline({ after: true }), status: `running`, doneAt: null } as Pipeline;
    const [run, after] = p.blocks;
    run.jobs = [
      { ...run.jobs[0], status: `passed`, startedAt: 1700000010, finishedAt: 1700000020 },
      { ...run.jobs[0], key: `p/Build#1`, status: `queued`, startedAt: null, finishedAt: null },
    ];
    after.jobs = [
      { ...after.jobs[0], status: `failed`, startedAt: 1700000070, finishedAt: 1700000080 },
      { ...after.jobs[0], key: `p/after#1`, status: `pending`, startedAt: null, finishedAt: null },
    ];
    const real = now.value;
    try {
      now.value = 1700000200;
      await show(p);
      expect(tabs().map((t) => t.querySelector(`.wf-map-time`).textContent)).to.deep.equal([`03:20`, `02:10`]);
    } finally {
      now.value = real;
    }
  });

  test(`a search or a step to a job behind another tab opens that tab, the pipeline and the job's block`, () => {
    const p = pipeline({ init: true, after: true });
    p.initBlock = { id: `p#init`, name: `Initialization`, deps: [], jobs: [], pipeline: p, init: true } as Block;
    p.initBlock.jobs = [{ key: `p#init#0`, block: p.initBlock } as Job];
    const blocks = [...p.blocks, p.initBlock];
    const wf = {
      pipelineById: new Map([[`p`, p]]),
      blocks: new Map(blocks.map((b) => [b.id, b])),
      jobs: new Map(blocks.flatMap((b) => b.jobs).map((j) => [j.key, j])),
    } as unknown as Workflow;
    const [run, after] = p.blocks;

    expect(reveal(wf, { kind: `job`, id: after.jobs[0].key, seq: 1 })).to.equal(true);
    expect(pipelineTabs.value.get(`p`)).to.equal(`after`);
    expect([...openPipelines.value]).to.deep.equal([`p`]);
    expect([...openBlocks.value]).to.deep.equal([after.id]);

    reveal(wf, { kind: `pipeline`, id: `p`, seq: 2 });
    expect(pipelineTabs.value.get(`p`)).to.equal(`after`);

    reveal(wf, { kind: `block`, id: p.initBlock.id, seq: 3 });
    expect(pipelineTabs.value.get(`p`)).to.equal(`init`);

    reveal(wf, { kind: `job`, id: run.jobs[0].key, seq: 4 });
    expect(pipelineTabs.value.get(`p`)).to.equal(`run`);
    expect([...openBlocks.value]).to.deep.equal([after.id, run.id]);
  });

  test(`"Open matches" opens the tab that holds all of a pipeline's matches, leaves a pipeline with matches on both, and moves one with matches on both off Init`, () => {
    const only = (id: string) => ({ ...pipeline({ after: true }), id });
    const [a, b, c, d] = [only(`a`), only(`b`), only(`c`), only(`d`)];
    for (const p of [a, b, c, d]) for (const blk of p.blocks) Object.assign(blk, { pipeline: p, id: `${p.id}/${blk.name}` });
    pipelineTabs.value = new Map([[`b`, `after`], [`c`, `after`], [`d`, `init`]]);
    const blocks = [a.blocks[1], b.blocks[0], c.blocks[0], c.blocks[1], d.blocks[0], d.blocks[1]];
    const h: Hits = { active: true, jobs: new Set(blocks.flatMap((blk) => blk.jobs)), blocks: new Set(blocks), pipelines: new Set([a, b, c, d]), perPipeline: new Map(), ordered: blocks.flatMap((blk) => blk.jobs) };

    openMatches(h);
    expect([...pipelineTabs.value]).to.deep.equal([[`b`, `run`], [`c`, `after`], [`d`, `run`], [`a`, `after`]]);
    expect([...openPipelines.value]).to.deep.equal([`a`, `b`, `c`, `d`]);
    expect([...openBlocks.value]).to.deep.equal(blocks.map((blk) => blk.id));
  });
});
