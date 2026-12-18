import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";
import { render } from "preact";
import { act } from "preact/test-utils";

import { PipelineTabs, pipelineTabs } from "./map";
import { Block, Pipeline, Status } from "./model";
import { now } from "./store";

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

  test(`opens a tab on click without selecting the pipeline, and keeps it per pipeline`, async () => {
    let selected = 0;
    root.addEventListener(`click`, () => selected++);
    await show(pipeline({ after: true }));
    await act(() => tabs()[1].click());
    expect(pipelineTabs.value.get(`p`)).to.equal(`after`);
    expect(tabs().map((t) => t.getAttribute(`aria-selected`))).to.deep.equal([`false`, `true`]);
    expect(selected).to.equal(0);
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
});
