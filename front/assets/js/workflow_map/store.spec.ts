import { expect } from "chai";
import { afterEach, beforeEach, describe, test } from "mocha";

import { ApiPipelineDetail } from "./model";
import { Config, cursor, details, ensureSelection, focus, focusOn, hits, popover, promote, query, queryJobs, refresh, resetState, results, scope, selected, showSkipped, statuses, step, togglePopover, toggleStatus, tree, workflow, writePipelineId } from "./store";

const detail = (id: string, blocks: ApiPipelineDetail[`blocks`]): ApiPipelineDetail => ({
  id,
  state: `DONE`,
  result: `PASSED`,
  error_html: null,
  init_job: null,
  done: true,
  promotions: [],
  blocks,
  after_jobs: [],
});

const job = (name: string, status: `passed` | `failed` | `skipped` = `passed`) => ({ id: `${name}-id`, name, status, started_at: 1, finished_at: 2, reused: false });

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

describe(`workflow map store`, () => {
  beforeEach(() => {
    resetState(`ci`);
    tree.value = {
      root_pipeline_id: `ci`,
      pipelines: [pipeline(`ci`, `Build & test`, null), pipeline(`e2e`, `E2E`, `ci`)],
    };
    details.value = {
      ci: detail(`ci`, [{ name: `Unit`, dependencies: [], jobs: [job(`jest 1`), job(`jest 2`, `failed`)] }]),
      e2e: detail(`e2e`, [{ name: `Playwright`, dependencies: [], jobs: [job(`shard 1`, `failed`), job(`shard 2`)] }]),
    };
  });

  test(`a status filter matches jobs across every pipeline in workflow order`, () => {
    toggleStatus(`failed`);

    expect(hits.value.ordered.map((j) => j.name)).to.deep.eq([`jest 2`, `shard 1`]);
    expect(hits.value.pipelines.size).to.eq(2);
  });

  test(`a query on a block name matches all of its jobs`, () => {
    query.value = `playwright`;

    expect(hits.value.ordered.map((j) => j.name)).to.deep.eq([`shard 1`, `shard 2`]);
  });

  test(`the jobs counted by the status chips follow the search, not the status filter`, () => {
    expect(queryJobs.value).to.have.length(4);

    query.value = `playwright`;
    expect(queryJobs.value.map((j) => j.name)).to.deep.eq([`shard 1`, `shard 2`]);

    toggleStatus(`failed`);
    expect(queryJobs.value.map((j) => j.name)).to.deep.eq([`shard 1`, `shard 2`]);
  });

  test(`skipped blocks are hidden by default, their dependencies folded, and the toggle brings them back`, () => {
    details.value = {
      ...details.value,
      ci: detail(`ci`, [
        { name: `Build`, dependencies: [], jobs: [job(`compile`)] },
        { name: `Optional`, dependencies: [`Build`], jobs: [job(`lint`, `skipped`), job(`audit`, `skipped`)] },
        { name: `Deploy`, dependencies: [`Optional`], jobs: [job(`ship`)] },
      ]),
    };

    expect(workflow.value.pipelineById.get(`ci`).blocks.map((b) => b.name)).to.deep.eq([`Build`, `Deploy`]);
    expect(workflow.value.pipelineById.get(`ci`).blocks[1].deps.map((b) => b.name)).to.deep.eq([`Build`]);
    expect(workflow.value.skippedBlocks).to.eq(1);
    expect(queryJobs.value.map((j) => j.name)).to.not.include(`lint`);

    showSkipped.value = true;

    expect(workflow.value.pipelineById.get(`ci`).blocks.map((b) => b.name)).to.deep.eq([`Build`, `Optional`, `Deploy`]);
    expect(workflow.value.pipelineById.get(`ci`).blocks[2].deps.map((b) => b.name)).to.deep.eq([`Optional`]);
    expect(queryJobs.value.map((j) => j.name)).to.include(`lint`);
  });

  test(`a pipeline id from the page url stays selected, and one that is not in the workflow falls back to the root`, () => {
    resetState(`e2e`);
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), pipeline(`e2e`, `E2E`, `ci`)] };

    expect(ensureSelection()).to.eq(null);
    expect(selected.value).to.eq(`e2e`);

    resetState(`gone`);
    tree.value = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null)] };

    expect(ensureSelection()).to.eq(`ci`);
    expect(selected.value).to.eq(`ci`);
  });

  test(`nothing is replaced before the workflow has loaded`, () => {
    resetState(`gone`);
    tree.value = null;

    expect(ensureSelection()).to.eq(null);
    expect(selected.value).to.eq(`gone`);
  });

  test(`selecting a pipeline rewrites only pipeline_id in the url, without a new history entry`, () => {
    const calls: string[] = [];
    const hist = { state: { keep: 1 }, replaceState: (_s: unknown, _t: string, url: string) => calls.push(url) };

    writePipelineId(`e2e`, `ci`, { href: `https://h/workflows/wf?a=1&pipeline_id=ci#top` }, hist);
    writePipelineId(`e2e`, `ci`, { href: `https://h/workflows/wf` }, hist);

    expect(calls).to.deep.eq([`https://h/workflows/wf?a=1&pipeline_id=e2e#top`, `https://h/workflows/wf?pipeline_id=e2e`]);
  });

  test(`the url is left alone when it already says the selected pipeline, or the root by default`, () => {
    const calls: string[] = [];
    const hist = { state: null, replaceState: (_s: unknown, _t: string, url: string) => calls.push(url) };

    writePipelineId(`e2e`, `ci`, { href: `https://h/workflows/wf?pipeline_id=e2e` }, hist);
    writePipelineId(`ci`, `ci`, { href: `https://h/workflows/wf` }, hist);
    writePipelineId(`e2e`, ``, { href: `https://h/workflows/wf` }, hist);
    writePipelineId(``, `ci`, { href: `https://h/workflows/wf` }, hist);
    writePipelineId(`ci`, `ci`, { href: `https://h/workflows/wf?pipeline_id=e2e` }, hist);

    expect(calls).to.deep.eq([`https://h/workflows/wf?pipeline_id=ci`]);
  });

  test(`stepping through matches wraps around and focuses each job`, () => {
    toggleStatus(`failed`);

    step(1);
    expect(cursor.value).to.eq(0);
    expect(focus.value.id).to.eq(`ci/Unit#1`);

    step(1);
    expect(selected.value).to.eq(`e2e`);

    step(1);
    expect(cursor.value).to.eq(0);

    step(-1);
    expect(cursor.value).to.eq(1);
  });

  test(`search results can be limited to the selected pipeline`, () => {
    query.value = `1`;

    expect(results.value.map((r) => r.label)).to.deep.eq([`jest 1`, `shard 1`]);

    scope.value = `pipeline`;
    selected.value = `e2e`;

    expect(results.value.map((r) => r.label)).to.deep.eq([`shard 1`]);
  });

  test(`combining a query with a status filter narrows the results`, () => {
    query.value = `shard`;
    toggleStatus(`passed`);

    expect(results.value.map((r) => r.label)).to.deep.eq([`shard 2`]);
    expect(statuses.value.has(`passed`)).to.eq(true);
  });

  test(`selecting a pipeline before the first load keeps the selection`, () => {
    resetState(`ci`);
    focusOn(`pipeline`, `e2e`);

    expect(selected.value).to.eq(`e2e`);
    expect(focus.value.id).to.eq(`e2e`);
  });
});

describe(`refresh`, () => {
  const config: Config = {
    workflowUrl: `/wf/map`,
    pipelinesUrl: `/wf/map/pipelines`,
    elkWorkerUrl: ``,
    selectedPipelineId: `ci`,
    pollInterval: 4000,
  };
  const starting = { name: `Staging`, trigger_url: `/promote`, can_promote: true, deployment: null, parameters: [], events: [{ pipeline_id: null, processed: false, result: ``, auto: false, triggered_at: 1, author: null }] };
  const realFetch = globalThis.fetch;
  let batches: { ids: string[], promotions: string[], }[];
  let served: unknown;
  let pipelines: Record<string, ApiPipelineDetail>;
  let failDetails: boolean;
  let dropped: Set<string>;
  let open: Set<string>;

  const running = (id: string, parent: string | null) => {
    pipelines[id] = { ...detail(id, []), state: `RUNNING`, result: ``, done: false };
    return { ...pipeline(id, id, parent), state: `RUNNING`, result: `` };
  };

  const fetchedTimes = (id: string) => batches.filter((b) => b.ids.includes(id)).length;

  beforeEach(() => {
    resetState(`ci`);
    batches = [];
    served = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null)] };
    pipelines = { ci: { ...detail(`ci`, []), done: false } };
    failDetails = false;
    dropped = new Set();
    open = new Set([`ci`]);
    globalThis.fetch = ((url: string) => {
      const [pathname, query] = url.split(`?`);
      const searchParams = new URLSearchParams(query);
      let body: unknown = served;
      if (pathname === config.pipelinesUrl) {
        const ids = searchParams.get(`ids`).split(`,`);
        const promotions = searchParams.get(`promotions`).split(`,`);
        batches.push({ ids, promotions });
        if (failDetails) return Promise.resolve(new Response(`{}`, { status: 500 }));
        body = { pipelines: ids.filter((id) => !dropped.has(id)).map((id) => ({ ...pipelines[id], promotions: promotions.includes(id) ? pipelines[id].promotions : null })) };
      }
      return Promise.resolve(new Response(JSON.stringify(body), { status: 200 }));
    }) as typeof fetch;
  });

  afterEach(() => {
    globalThis.fetch = realFetch;
  });

  test(`fetches every due pipeline in one request`, async () => {
    served = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), { ...pipeline(`e2e`, `E2E`, `ci`), state: `RUNNING` }] };
    pipelines.e2e = { ...detail(`e2e`, []), done: false };
    await refresh(config, open);

    expect(batches).to.deep.eq([{ ids: [`ci`, `e2e`], promotions: [`ci`, `e2e`] }]);
  });

  test(`once loaded, polls only the open pipelines`, async () => {
    served = { root_pipeline_id: `ci`, pipelines: [running(`ci`, null), running(`e2e`, `ci`), running(`deploy`, `ci`)] };
    await refresh(config, open);
    await refresh(config, open);
    await refresh(config, open);

    expect(batches.map((b) => b.ids)).to.deep.eq([[`ci`, `e2e`, `deploy`], [`ci`], [`ci`]]);
  });

  test(`opening a pipeline adds it to the next poll and closing it drops it`, async () => {
    served = { root_pipeline_id: `ci`, pipelines: [running(`ci`, null), running(`e2e`, `ci`), running(`deploy`, `ci`)] };
    await refresh(config, open);
    open.add(`e2e`);
    await refresh(config, open);
    open.delete(`e2e`);
    await refresh(config, open);
    open.add(`e2e`);
    await refresh(config, open);

    expect(batches.map((b) => b.ids)).to.deep.eq([[`ci`, `e2e`, `deploy`], [`ci`, `e2e`], [`ci`], [`ci`, `e2e`]]);
  });

  test(`a closed pipeline is fetched once when its state changes`, async () => {
    served = { root_pipeline_id: `ci`, pipelines: [running(`ci`, null), running(`e2e`, `ci`)] };
    await refresh(config, open);
    await refresh(config, open);
    served = { root_pipeline_id: `ci`, pipelines: [running(`ci`, null), pipeline(`e2e`, `E2E`, `ci`)] };
    await refresh(config, open);
    await refresh(config, open);

    expect(batches.map((b) => b.ids)).to.deep.eq([[`ci`, `e2e`], [`ci`], [`ci`, `e2e`], [`ci`]]);
  });

  test(`keeps fetching a finished pipeline until its after pipeline jobs are done`, async () => {
    await refresh(config, open);
    await refresh(config, open);
    pipelines.ci = detail(`ci`, []);
    await refresh(config, open);
    await refresh(config, open);

    expect(fetchedTimes(`ci`)).to.eq(3);
    expect(details.value.ci.done).to.eq(true);
  });

  test(`skips the promotions of a running pipeline it already knows and keeps the last ones`, async () => {
    served = { root_pipeline_id: `ci`, pipelines: [{ ...pipeline(`ci`, `Build & test`, null), state: `RUNNING` }] };
    pipelines.ci = { ...pipelines.ci, promotions: [{ ...starting, events: [] }] };
    await refresh(config, open);
    await refresh(config, open);

    expect(batches.map((b) => b.promotions)).to.deep.eq([[`ci`], [``]]);
    expect(details.value.ci.promotions.map((p) => p.name)).to.deep.eq([`Staging`]);
  });

  test(`fetches the promotions of a pipeline once its switch appears`, async () => {
    served = { root_pipeline_id: `ci`, pipelines: [{ ...pipeline(`ci`, `Build & test`, null), state: `INITIALIZING`, result: `` }] };
    pipelines.ci = { ...detail(`ci`, []), state: `INITIALIZING`, result: ``, done: false };
    await refresh(config, open);
    served = { root_pipeline_id: `ci`, pipelines: [{ ...pipeline(`ci`, `Build & test`, null), state: `RUNNING`, result: ``, switch_id: `switch-1` }] };
    pipelines.ci = { ...detail(`ci`, []), state: `RUNNING`, result: ``, done: false, promotions: [{ ...starting, events: [] }] };
    await refresh(config, open);
    await refresh(config, open);

    expect(batches.map((b) => b.promotions)).to.deep.eq([[`ci`], [`ci`], [``]]);
    expect(details.value.ci.promotions.map((p) => p.name)).to.deep.eq([`Staging`]);
  });

  test(`fetches a finished pipeline again when a new promoted pipeline appears under it`, async () => {
    pipelines.ci = detail(`ci`, []);
    await refresh(config, open);
    await refresh(config, open);
    served = { root_pipeline_id: `ci`, pipelines: [pipeline(`ci`, `Build & test`, null), pipeline(`e2e`, `E2E`, `ci`)] };
    pipelines.e2e = detail(`e2e`, []);
    await refresh(config, open);

    expect(fetchedTimes(`ci`)).to.eq(2);
    expect(batches.at(-1).promotions).to.deep.eq([`ci`, `e2e`]);
  });

  test(`keeps fetching a finished pipeline while one of its promotions is starting`, async () => {
    pipelines.ci = { ...detail(`ci`, []), promotions: [starting] };
    await refresh(config, open);
    await refresh(config, open);

    expect(fetchedTimes(`ci`)).to.eq(2);
  });

  test(`asks again for promotions that didn't come back`, async () => {
    pipelines.ci = { ...detail(`ci`, []), promotions: null };
    await refresh(config, open);
    pipelines.ci = { ...detail(`ci`, []), promotions: [{ ...starting, events: [] }] };
    await refresh(config, open);
    await refresh(config, open);

    expect(batches.map((b) => b.promotions)).to.deep.eq([[`ci`], [`ci`]]);
    expect(details.value.ci.promotions.map((p) => p.name)).to.deep.eq([`Staging`]);
  });

  test(`stops asking for promotions that keep failing to load`, async () => {
    pipelines.ci = { ...detail(`ci`, []), promotions: null };
    await refresh(config, open);
    await refresh(config, open);
    await refresh(config, open);
    await refresh(config, open);

    expect(fetchedTimes(`ci`)).to.eq(2);
    expect(details.value.ci.promotions).to.deep.eq([]);
  });

  test(`keeps asking for a pipeline the server left out of its answer`, async () => {
    pipelines.ci = { ...detail(`ci`, []), promotions: [{ ...starting, events: [] }] };
    await refresh(config, open);
    const ci = workflow.value.pipelineById.get(`ci`);
    await promote(ci, ci.promotions[0], {});
    dropped.add(`ci`);
    await refresh(config, open);
    await refresh(config, open);
    await refresh(config, open);
    dropped.delete(`ci`);
    await refresh(config, open);
    await refresh(config, open);

    expect(fetchedTimes(`ci`)).to.eq(5);
  });

  test(`keeps the refresh after a promote when the request fails`, async () => {
    pipelines.ci = { ...detail(`ci`, []), promotions: [{ ...starting, events: [] }] };
    await refresh(config, open);
    const ci = workflow.value.pipelineById.get(`ci`);
    await promote(ci, ci.promotions[0], {});
    failDetails = true;
    await refresh(config, open);
    failDetails = false;
    await refresh(config, open);
    await refresh(config, open);

    expect(fetchedTimes(`ci`)).to.eq(3);
  });

  test(`reports whether anything changed`, async () => {
    expect(await refresh(config, open)).to.eq(true);
    expect(await refresh(config, open)).to.eq(false);
    pipelines.ci = { ...pipelines.ci, result: `FAILED` };
    expect(await refresh(config, open)).to.eq(true);
    pipelines.ci = detail(`ci`, []);
    await refresh(config, open);
    expect(await refresh(config, open)).to.eq(false);
    expect(batches.length).to.eq(4);
  });

  test(`drops the results of a refresh started before the page was left`, async () => {
    const pending = refresh(config, open);
    resetState(`other`);
    await pending;

    expect(tree.value).to.eq(null);
    expect(details.value).to.deep.eq({});
  });
});

describe(`togglePopover`, () => {
  const at = (left: number, top: number, right: number, bottom: number) => ({ getBoundingClientRect: () => ({ left, top, right, bottom }) }) as unknown as Element;

  afterEach(() => {
    popover.value = null;
  });

  test(`opens under its button, remembers the frame it belongs to, and closes on a second click`, () => {
    togglePopover(`runs`, `group:ci:Deploy`, at(300, 100, 360, 124), at(40, 80, 380, 400));
    expect(popover.value).to.deep.equal({ kind: `runs`, id: `group:ci:Deploy`, x: 300, y: 128, beside: { left: 40, right: 380, top: 80 } });
    togglePopover(`runs`, `group:ci:Deploy`, at(300, 100, 360, 124));
    expect(popover.value).to.equal(null);
    togglePopover(`promote`, `ci`, at(10, 20, 60, 44));
    expect(popover.value).to.deep.equal({ kind: `promote`, id: `ci`, x: 10, y: 48 });
  });
});
